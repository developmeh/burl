module PlantUML
  module Txt
    # The classic engine's layout and drawing for one page of text art.
    # Each rule cites the Java it ports, at `208af3a`.
    class Classic
      # `ParticipantBox` with `maxAsciiMessageLength` unset.
      OUT_MARGIN = 5

      # A participant's column: `ParticipantBox`, drawn with
      # `ComponentTextParticipant`.
      class Box
        property x : Float64
        getter lines : Array(String)
        # `ComponentTextParticipant.getPreferredWidth`: the text width
        # made even, plus 3, so always odd.
        getter width : Int32
        # `ComponentTextParticipant.getPreferredHeight`: lines + 2.
        getter height : Int32

        def initialize(@x, @lines)
          @width = Width.display(@lines).tdiv(2) * 2 + 3
          @height = @lines.size + 2
        end

        # `ParticipantBox.getCenterX`.
        def center : Float64
          @x + @width / 2.0 + OUT_MARGIN
        end

        # `ParticipantBox.getMaxX`.
        def max_x : Float64
          @x + @width + 2 * OUT_MARGIN
        end
      end

      # One message as the classic engine lays it out (`Step1Message`).
      class Msg
        getter from : Int32 # index into the boxes, sender
        getter to : Int32   # receiver
        getter lines : Array(String)
        getter? dotted : Bool
        getter? both : Bool
        # The self-message was written reversed (`A <- A`):
        # `ArrowConfiguration.isReverseDefine`.
        getter? reverse_define : Bool
        property y = 0.0

        # `-[hidden]>`: the components' `drawU` return before drawing,
        # so the message keeps its rows and its width and shows nothing.
        getter? hidden : Bool

        def initialize(@from, @to, @lines, @dotted, @both, @reverse_define, @hidden)
        end

        def self? : Bool
          @from == @to
        end

        # `ComponentTextArrow` / `ComponentTextSelfArrow` preferred sizes.
        def width : Int32
          w = Width.display(@lines)
          self? ? w + 8 : w + 2
        end

        def height : Int32
          self? ? @lines.size + 3 : @lines.size + 2
        end
      end

      # A note on its own row: `NoteBox`, drawn with `ComponentTextNote`.
      # `p2` is set for a note over two columns (`OVER_SEVERAL`), the two
      # in left-to-right order; `across` is over the first and the last.
      class NoteEv
        enum Place
          Left
          Right
          Over
          Several
        end

        getter place : Place
        getter p1 : Int32
        getter p2 : Int32
        getter lines : Array(String)
        getter shape : NoteShape
        property y = 0.0

        def initialize(@place, @p1, @p2, @lines, @shape)
        end

        # `ComponentTextNote.getPreferredHeight` / `getPreferredWidth`.
        def height : Int32
          @lines.size + 2
        end

        def comp_width : Int32
          Width.display(@lines) + 7
        end
      end

      @boxes = [] of Box
      @events = [] of Msg | NoteEv
      # `ConstraintSet`'s list: the LEFT border, the boxes, the RIGHT
      # border. The borders are positions whose centre is themselves.
      @left = 0.0
      @right = 0.0
      @constraints = {} of {Int32, Int32} => Float64
      @head_height = 0
      @free_y = 0

      def initialize(@diagram : Diagram)
        Classic.check(@diagram)
        build
        layout
      end

      def lines : Array(String)
        area = CharArea.new
        draw(area)
        area.lines
      end

      # Text as a `Display`. A real newline -- the multi-line participant
      # form joins its lines with one -- separates lines; each line is
      # then read as `Display.getWithNewlines` reads it. A message with no
      # label still has one, empty, line: the oracle gives it the same
      # three rows as a one-line label (measured, an unlabelled `A -> B`).
      def self.display(text : String?) : Array(String)
        return [""] if text.nil? || text.empty?
        text.split('\n').flat_map { |piece| escaped_lines(piece) }
      end

      # `Display.getWithNewlines` (`klimt/creole/Display.java:259-340`):
      # `\n`, `\r` and `\l` end a line, `\t` is a tab, `\\` is one
      # backslash, and any other `\x` stays as written. Inside `[[...]]`,
      # `<math>...</math>` and `<latex>...</latex>` nothing is read.
      def self.escaped_lines(s : String) : Array(String)
        result = [] of String
        current = String::Builder.new
        raw = false
        chars = s.chars
        i = 0
        while i < chars.size
          c = chars[i]
          rest = s[i..]
          if rest.starts_with?("<math>") || rest.starts_with?("<latex>") || rest.starts_with?("[[")
            raw = true
          elsif rest.starts_with?("</math>") || rest.starts_with?("</latex>") || rest.starts_with?("]]")
            raw = false
          end
          if !raw && c == '\\' && i < chars.size - 1
            c2 = chars[i + 1]
            i += 1
            case c2
            when 'n', 'r', 'l'
              result << current.to_s
              current = String::Builder.new
            when 't'  then current << '\t'
            when '\\' then current << '\\'
            else           current << c << c2
            end
          else
            current << c
          end
          i += 1
        end
        result << current.to_s
        result
      end

      private def build : Nil
        free_x = 0.0
        index = {} of String => Int32
        UnlinkedFold.columns(@diagram).each do |p|
          box = Box.new(free_x, Classic.display(p.name))
          index[p.id] = @boxes.size
          @boxes << box
          free_x = box.max_x # `DrawableSetInitializer.prepareParticipant`
        end
        @right = free_x
        @diagram.elements.each do |el|
          case el
          when Message
            a = el.arrow
            @events << Msg.new(index[el.sender], index[el.receiver], Classic.display(el.label),
              a.style.dotted?, Classic.both_ways?(a), a.direction.right_to_left?, a.hidden?)
          when Note
            @events << note_event(el, index)
          end
        end
      end

      # `DrawableSetInitializer.createNoteBox`: over two columns, the two
      # are taken in left-to-right order; `across` names none, and is over
      # the first column and the last.
      private def note_event(n : Note, index : Hash(String, Int32)) : NoteEv
        lines = Classic.display(n.text)
        cols = n.participants.map { |p| index[p] }
        case n.position
        when .left_of?  then NoteEv.new(NoteEv::Place::Left, cols[0], cols[0], lines, n.shape)
        when .right_of? then NoteEv.new(NoteEv::Place::Right, cols[0], cols[0], lines, n.shape)
        when .across?   then NoteEv.new(NoteEv::Place::Several, 0, @boxes.size - 1, lines, n.shape)
        else
          return NoteEv.new(NoteEv::Place::Over, cols[0], cols[0], lines, n.shape) if cols.size == 1
          a, b = cols[0], cols[1]
          a, b = b, a if @boxes[a].center > @boxes[b].center
          NoteEv.new(NoteEv::Place::Several, a, b, lines, n.shape)
        end
      end

      # `ArrowConfiguration.getArrowDirection` is `BOTH_DIRECTION` when
      # both its heads are something other than NONE, and `CommandArrow`
      # gives the pointing end a head always, so the question is the
      # other end. A cross there is a head (`x->`, `x-`, `<-x` draw as
      # `<──>`); a circle is a decoration, not a head (`o->x` points one
      # way). Measured against 1.2026.3: 03 T24, T27, T29.
      def self.both_ways?(a : Arrow) : Bool
        return true if a.direction.bidirectional?
        tail = a.direction.left_to_right? ? a.left_head : a.right_head
        !tail.none? && !tail.circle?
      end

      # `DrawableSetInitializer.createDrawableSet`. A note takes its row
      # and sets no constraint (`prepareNote`); only the missing-space
      # pass makes room for it.
      private def layout : Nil
        @head_height = @boxes.max_of(&.height)
        @free_y = @head_height
        @events.each do |m|
          m.y = @free_y.to_f
          @free_y += m.height
          next if m.is_a?(NoteEv)
          if m.self?
            i = slot(m.from)
            constrain(i, m.reverse_define? ? i - 1 : i + 1, m.width.to_f)
          else
            constrain(slot(m.from), slot(m.to), m.width.to_f)
          end
        end
        take_constraints
        missing_space
      end

      # A box's place in `ConstraintSet`'s list: after the LEFT border.
      private def slot(box : Int32) : Int32
        box + 1
      end

      private def center(slot : Int32) : Float64
        return @left if slot == 0
        return @right if slot == @boxes.size + 1
        @boxes[slot - 1].center
      end

      private def push(from_slot : Int32, delta : Float64) : Nil
        (from_slot..@boxes.size + 1).each do |s|
          if s == 0
            @left += delta
          elsif s == @boxes.size + 1
            @right += delta
          else
            @boxes[s - 1].x += delta
          end
        end
      end

      # `Constraint.ensureValue`, keyed by the pair in list order.
      private def constrain(a : Int32, b : Int32, value : Float64) : Nil
        key = a < b ? {a, b} : {b, a}
        @constraints[key] = value if value > (@constraints[key]? || 0.0)
      end

      # `ConstraintSet.takeConstraintIntoAccount`: for every distance,
      # nearest first, push the later of each pair until the centres are
      # the constraint apart.
      private def take_constraints : Nil
        n = @boxes.size + 2
        (1...n).each do |dist|
          (0...n - dist).each do |i|
            space = @constraints[{i, i + dist}]? || 0.0
            ensure_space_after(i, i + dist, space)
          end
        end
      end

      private def ensure_space_after(p1 : Int32, p2 : Int32, space : Float64) : Nil
        if center(p1) > center(p2)
          ensure_space_after(p2, p1, space)
          return
        end
        existing = center(p2) - center(p1)
        push(p2, space - existing) if existing < space
      end

      # `DrawableSetInitializer.prepareMissingSpace`: room for anything
      # that starts left of 0 or ends right of the last column. A note
      # left of the first column is what pushes everything right.
      private def missing_space : Nil
        free_x = @right
        missing1 = 0.0
        missing2 = 0.0
        @events.each do |ev|
          start = start_x(ev)
          missing1 = -start if -start > missing1
          delta2 = start + extent(ev) - free_x
          missing2 = delta2 if delta2 > missing2
        end
        push(0, missing1) if missing1 > 0
        @free_x = @right + missing2
      end

      @free_x = 0.0

      # The width `prepareMissingSpace` reaches with: an arrow's preferred
      # width or its span, whichever is more; a note's preferred width.
      private def extent(ev : Msg | NoteEv) : Float64
        case ev
        in NoteEv then note_width(ev)
        in Msg    then ev.self? ? ev.width.to_f : {ev.width.to_f, actual_width(ev)}.max
        end
      end

      # `MessageArrow.getStartingX` (the left column's centre) and
      # `MessageSelfArrow.getStartingX`.
      private def start_x(m : Msg) : Float64
        c = @boxes[m.from].center
        return (m.reverse_define? ? c - m.width : c) if m.self?
        {c, @boxes[m.to].center}.min
      end

      # `NoteBox.getStartingX`, with every lifeline at level 0, so its
      # live segment is the column's centre alone. Truncated as the
      # reference truncates it, to an `int`.
      private def start_x(n : NoteEv) : Float64
        w = note_width(n)
        c = @boxes[n.p1].center
        x = case n.place
            in .left?    then c - w
            in .right?   then c
            in .over?    then c - w / 2
            in .several? then (c + @boxes[n.p2].center) / 2.0 - w / 2.0
            end
        x.to_i.to_f
      end

      # `NoteBox.getPreferredWidth`: over two columns, at least from the
      # first head's left edge to the second's right margin.
      private def note_width(n : NoteEv) : Float64
        w = n.comp_width.to_f
        return w unless n.place.several?
        span = @boxes[n.p2].max_x - (@boxes[n.p1].x + OUT_MARGIN)
        span > w ? span : w
      end

      # `MessageArrow.getActualWidth`: centre to centre.
      private def actual_width(m : Msg) : Float64
        (@boxes[m.to].center - @boxes[m.from].center).abs
      end

      # `DrawableSet.drawU22`: every event, the lifelines, heads and tails,
      # then every event again -- so arrows end up over the lifelines,
      # and a note blanks the lifeline inside it and marks where its
      # rules cross one.
      private def draw(area : CharArea) : Nil
        total = @free_y + @head_height # the tail is as tall as the head
        @events.each { |ev| draw_event(area, ev) }
        @boxes.each { |b| draw_lifeline(area, b) }
        @boxes.each { |b| draw_head(area, b, (@head_height - b.height).to_f, true) }
        @boxes.each { |b| draw_head(area, b, (total - @head_height - 1).to_f, false) }
        @events.each { |ev| draw_event(area, ev) }
      end

      private def draw_event(area : CharArea, ev : Msg | NoteEv) : Nil
        case ev
        in Msg    then draw_msg(area, ev)
        in NoteEv then draw_note(area, ev)
        end
      end

      # `ComponentTextNote.drawU`, in the area `NoteBox` gives it: the
      # preferred width, truncated, less one.
      private def draw_note(area : CharArea, n : NoteEv) : Nil
        g = Translated.new(area, start_x(n).to_i, n.y.to_i)
        width = note_width(n).to_i - 1
        height = n.height
        g.fill_rect(' ', 2, 1, width - 3, height - 2)
        if n.shape.folded?
          g.note_unicode(2, 0, width - 2, height)
        else
          g.box_unicode(2, 0, width - 2, height)
        end
        g.strings(n.lines, 3, 1)
      end

      # `ParticipantBox.drawLineU22` with `ComponentTextLine`: the column
      # `(width - 1) / 2` of the box's full width, from three lines above
      # the body's top to its bottom.
      private def draw_lifeline(area : CharArea, b : Box) : Nil
        width = b.width + 2 * OUT_MARGIN
        g = Translated.new(area, b.x.to_i, @head_height)
        g.v_line('│', (width - 1).tdiv(2), -3, @free_y - @head_height)
      end

      # `ComponentTextParticipant.drawU`, as a head or a footbox.
      private def draw_head(area : CharArea, b : Box, y : Float64, head : Bool) : Nil
        g = Translated.new(area, (b.x + OUT_MARGIN).to_i, y.to_i)
        text = Width.display(b.lines)
        g.fill_rect(' ', 0, 0, text + 2, b.height)
        g.box_unicode(0, 0, text + 2, b.height)
        if head
          g.draw('┬', (b.width - 1).tdiv(2), b.height - 1)
        else
          g.draw('┴', (b.width - 1).tdiv(2), 0)
        end
        g.strings(b.lines, 1, 1)
      end

      private def draw_msg(area : CharArea, m : Msg) : Nil
        g = Translated.new(area, start_x(m).to_i, m.y.to_i)
        return if m.hidden?
        m.self? ? draw_self(g, m) : draw_arrow(g, m)
      end

      # `ComponentTextArrow.drawU`.
      private def draw_arrow(g : Translated, m : Msg) : Nil
        width = actual_width(m).to_i
        y = m.height - 2
        g.h_line('─', y, 1, width)
        (1...width).step(2) { |i| g.draw(' ', i, y) } if m.dotted?
        rightward = @boxes[m.to].center > @boxes[m.from].center
        g.draw('>', width - 1, y) if rightward || m.both?
        g.draw('<', 1, y) if !rightward || m.both?
        g.strings(m.lines, (width - Width.display(m.lines)).tdiv(2), 0)
      end

      # `ComponentTextSelfArrow.drawU` -- the dotted form draws an ASCII
      # `|` even in Unicode text art, as the reference implementation does.
      private def draw_self(g : Translated, m : Msg) : Nil
        width = m.width
        height = m.height - 1
        g.fill_rect(' ', 1, 0, width - 2, height)
        if m.dotted?
          g.string("─ ─ ┐", 1, 0)
          g.string("|", 5, 1)
          g.string("< ─ ┘", 1, 2)
        else
          g.string("────┐", 1, 0)
          g.string("│", 5, 1)
          g.string("<───┘", 1, 2)
        end
        g.strings(m.lines, 7, 1)
      end
    end
  end
end
