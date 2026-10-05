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

      @boxes = [] of Box
      @msgs = [] of Msg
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

      # The constructs slice 11a draws; anything else is `NotDrawn`,
      # naming the first construct `blockers` finds.
      def self.check(d : Diagram) : Nil
        if first = blockers(d).first?
          raise NotDrawn.new(first)
        end
      end

      # Every construct in `d` the text art does not draw yet, once each,
      # in the order the diagram meets them.
      def self.blockers(d : Diagram) : Array(String)
        found = [] of String
        found << "a refused diagram" unless d.renderable?
        found << "title, header, footer, caption or legend" if d.title || d.header || d.footer || d.caption || d.legend
        found << "skinparam" unless d.skinparams.empty?
        found << "hide footbox" unless d.footbox?
        UnlinkedFold.columns(d).each do |p|
          found << "#{p.kind.to_s.downcase} head" unless p.kind.participant?
          found << "box" if p.enclosure
          found << "stereotype" if p.stereotype
          text_blockers(p.name, found)
        end
        d.elements.each do |el|
          case el
          when ParticipantDecl
          when Message then message_blockers(el, found)
          else              found << el.class.name.sub("PlantUML::", "")
          end
        end
        found.uniq
      end

      private def self.message_blockers(m : Message, found : Array(String)) : Nil
        found << "message to or from the diagram's edge" if m.from.in?("[", "]") || m.to.in?("[", "]")
        found << "activation, creation or destruction on a message" if m.activates? || m.deactivates? || m.creates? || m.destroys?
        found << "& parallel message" if m.parallel?
        found << "multicast message" unless m.multicast.empty?
        m.label.try { |l| text_blockers(l, found) }
        # Nothing of the arrow itself is a blocker. `ComponentTextArrow`
        # and `ComponentTextSelfArrow` read only its direction, whether
        # it is dotted and whether it is hidden: a cross, a thin or half
        # head, a circle, a colour or a slant all draw as `>` and `<`.
      end

      # Text the preprocessor would have rewritten: a builtin call such as
      # `%upper("hi")` (09 T132) or `%autonumber%`. The shard has no
      # preprocessor, so the text art refuses it rather than print it raw.
      private def self.text_blockers(text : String, found : Array(String)) : Nil
        if m = text.match(/%[A-Za-z_]\w*(?:\s*\(|%)/)
          found << "preprocessor call #{m[0]}"
        end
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
        @diagram.messages.each do |m|
          a = m.arrow
          @msgs << Msg.new(index[m.sender], index[m.receiver], Classic.display(m.label),
            a.style.dotted?, Classic.both_ways?(a), a.direction.right_to_left?, a.hidden?)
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

      # `DrawableSetInitializer.createDrawableSet`, for 11a's events.
      private def layout : Nil
        @head_height = @boxes.max_of(&.height)
        @free_y = @head_height
        @msgs.each do |m|
          m.y = @free_y.to_f
          @free_y += m.height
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
      # that starts left of 0 or ends right of the last column.
      private def missing_space : Nil
        free_x = @right
        missing1 = 0.0
        missing2 = 0.0
        @msgs.each do |m|
          start = start_x(m)
          missing1 = -start if -start > missing1
          width = m.self? ? m.width.to_f : {m.width.to_f, actual_width(m)}.max
          delta2 = start + width - free_x
          missing2 = delta2 if delta2 > missing2
        end
        # Cannot fire for 11a's events: a reversed self-message, the one
        # that starts left of its column, is already held clear of the
        # LEFT border by its constraint. Kept as the reference has it;
        # a later event (a note on the left) is what will reach it.
        push(0, missing1) if missing1 > 0
        @free_x = @right + missing2
      end

      @free_x = 0.0

      # `MessageArrow.getStartingX` (the left column's centre) and
      # `MessageSelfArrow.getStartingX`.
      private def start_x(m : Msg) : Float64
        c = @boxes[m.from].center
        return (m.reverse_define? ? c - m.width : c) if m.self?
        {c, @boxes[m.to].center}.min
      end

      # `MessageArrow.getActualWidth`: centre to centre.
      private def actual_width(m : Msg) : Float64
        (@boxes[m.to].center - @boxes[m.from].center).abs
      end

      # `DrawableSet.drawU22`: arrows, lifelines, heads and tails, then
      # the arrows again, so they end up over the lifelines.
      private def draw(area : CharArea) : Nil
        total = @free_y + @head_height # the tail is as tall as the head
        @msgs.each { |m| draw_msg(area, m) }
        @boxes.each { |b| draw_lifeline(area, b) }
        @boxes.each { |b| draw_head(area, b, (@head_height - b.height).to_f, true) }
        @boxes.each { |b| draw_head(area, b, (total - @head_height - 1).to_f, false) }
        @msgs.each { |m| draw_msg(area, m) }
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
