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
        # Its activation bars.
        getter life = Life.new
        # The y its creating message gives it (`LivingParticipantBox.create`).
        property create : Float64? = nil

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

        # Notes anchored to this message (`note left` / `note right` after
        # it), drawn with it on its row: `ArrowAndNoteBox`.
        getter notes = [] of NoteEv
        # How far the arrow sits below the row's top when a note is taller
        # (`ArrowAndNoteBox`'s `pushToDown`: half the difference, once per note).
        property dy = 0.0
        # The kinds of the life events tied to it, in order
        # (`AbstractMessage.lifeEventsType`).
        getter life_kinds = [] of LifeEv::Kind
        # The columns its life events deactivated or destroyed
        # (`noActivationAuthorized2`).
        getter ended = [] of Int32
        # It creates its receiver (`create`, `**`).
        property? creates = false
        # How far notes push a created head down (`ArrowAndNoteBox` around
        # an `ArrowAndParticipant`).
        property head_dy = 0.0

        def initialize(@from, @to, @lines, @dotted, @both, @reverse_define, @hidden)
        end

        def self? : Bool
          @from == @to
        end

        def activates? : Bool
          @life_kinds.includes?(LifeEv::Kind::Activate)
        end

        def deactivates? : Bool
          @life_kinds.includes?(LifeEv::Kind::Deactivate)
        end

        # `AbstractMessage.isActivateAndDeactive`: its first life event
        # activates, and one deactivates or destroys. Such a message is
        # given 30 more (`marginActivateAndDeactive`) -- 30 rows of text. A
        # message that creates never is: its first life event is the CREATE
        # queued before it (`SequenceDiagram.addMessage` adds `pendingCreate`
        # first, and `**` queues one the same way), so `firstIsActivate`
        # stays false whatever is tied to it after.
        def activate_and_deactivate? : Bool
          !@creates && @life_kinds.first? == LifeEv::Kind::Activate &&
            (deactivates? || @life_kinds.includes?(LifeEv::Kind::Destroy))
        end

        # `getArrowYStartLevel`: the row's top, pushed down past a taller
        # note (`ArrowAndNoteBox`).
        def arrow_y : Float64
          @y + @dy
        end

        # `getPosYendLevel`: the arrow's y, after that margin.
        def y_end : Float64
          arrow_y + (activate_and_deactivate? ? 30 : 0)
        end

        # `Step1Message.createMessageSelfArrow`'s `deltaY`: half a bar up
        # when it activates, half down when it deactivates.
        def self_dy : Float64
          (activates? ? -Life::BAR / 2 : 0.0) + (deactivates? ? Life::BAR / 2 : 0.0)
        end

        # `ComponentTextArrow` / `ComponentTextSelfArrow` preferred sizes.
        def width : Int32
          w = Width.display(@lines)
          self? ? w + 8 : w + 2
        end

        def height : Int32
          self? ? @lines.size + 3 : @lines.size + 2
        end

        # `ArrowAndNoteBox.getPreferredHeight`: the tallest of the arrow
        # and its notes.
        def row_height : Int32
          @notes.reduce(height) { |h, n| {h, n.height}.max }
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
        # `NoteBox.pushToRight`, added after the starting x is truncated: a
        # note right of a self-message clears its loop.
        property dx = 0.0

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
      alias Event = Msg | NoteEv | ExoEv | LifeEv | RefEv | GapEv | DelayEv | DividerEv | NewpageEv | GroupEv | ElseEv | TailEv

      # The groups open while `build` walks the stream (`InGroupablesStack`).
      @open = [] of {GroupEv, InGroupList}

      @events = [] of Event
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

      private def build : Nil
        free_x = 0.0
        index = {} of String => Int32
        UnlinkedFold.columns(@diagram).each do |p|
          box = Box.new(free_x, head_lines(p))
          index[p.id] = @boxes.size
          @boxes << box
          free_x = box.max_x # `DrawableSetInitializer.prepareParticipant`
        end
        @right = free_x
        anchors = GroupFold.group_fold(@diagram.elements).note_anchor
        msgs = {} of Int32 => Msg
        last = nil.as(Msg?)
        pending = nil.as(Int32?)
        # A message or a group's `end` has come (`lastEventWithDeactivate`
        # set): life events are tied to it. And how many `activate` lines each
        # column had before (`incInitialLife`).
        tied = false
        initial_count = Hash(Int32, Int32).new(0)
        @diagram.elements.each_with_index do |el, i|
          case el
          when Lifeline
            if el.action.create?
              pending = index[el.target]
              next
            end
            kind = LifeEv::Kind.parse(el.action.to_s)
            initial_life_check(index[el.target], kind, initial_count) unless tied
            life_event(index[el.target], kind, last, command: true, initial: !tied)
          when Message
            tied = true
            if el.sender.in?("[", "]") || el.receiver.in?("[", "]")
              add_exo(el, index)
              next
            end
            m = add_message(el, index, pending)
            pending = nil
            msgs[i] = last = m
          when Ref
            r = ref_event(el, index)
            @events << r
            enclose(r, r.p1, r.p2)
          when GroupStart then open_group(el)
          when GroupElse  then add_else(el)
          when GroupEnd
            # `SequenceDiagram.grouping`: the `end` becomes the event later life
            # events tie to, and it carries no message.
            last = nil
            tied = true
            close_group
          when Spacer
            @events << spacer_event(el)
          when Divider
            @events << divider_event(el)
          when Newpage
            @events << NewpageEv.new
          when Note then add_note(el, anchors[i]?.try { |at| msgs[at]? }, index)
          end
        end
      end

      # `Participant.getDisplay`: the name's lines, with the stereotype as a
      # first line `<<text>>` -- unless `hide stereotype` hides it.
      private def head_lines(p : Participant) : Array(String)
        lines = Classic.display(p.name)
        s = p.stereotype
        return lines if s.nil? || @diagram.hides.stereotype?
        ["<<#{s}>>"] + lines
      end

      private def add_exo(el : Message, index : Hash(String, Int32)) : Nil
        e = exo_event(el, index)
        @events << e
        enclose(e, e.col)
      end

      private def add_message(el : Message, index : Hash(String, Int32), pending : Int32?) : Msg
        a = el.arrow
        m = Msg.new(index[el.sender], index[el.receiver], Classic.display(el.label),
          a.style.dotted?, Classic.both_ways?(a), a.direction.right_to_left?, a.hidden?)
        m.creates = el.creates? || pending == m.to
        @events << m
        enclose(m, m.from, m.to)
        message_life(el, m)
        m
      end

      # A block note with no body lines is not drawn at all; an empty
      # one-line note, or a block with one blank line, is an empty box (05
      # T58, T96, D21: `Note#drawn?`). A note on a message is drawn with
      # it; one anchored to nothing is not drawn (05 D21).
      private def add_note(el : Note, anchor : Msg?, index : Hash(String, Int32)) : Nil
        return unless el.drawn?
        if el.position.left? || el.position.right?
          anchor.try { |m| m.notes << message_note(el, m) }
        else
          ne = note_event(el, index)
          @events << ne
          enclose(ne)
        end
      end

      # `SequenceDiagram.activate` with no event yet to tie to: an activation
      # is initial life, and a deactivation or destruction of a column with
      # none is refused ("You cannot deactivate here"). The parse accepts one
      # after a divider (1.2026.8's anchor rule, 04 B13); text art follows
      # 1.2026.3 (decision K).
      private def initial_life_check(col : Int32, kind : LifeEv::Kind, count : Hash(Int32, Int32)) : Nil
        if kind.activate?
          count[col] += 1
        elsif count[col] == 0
          raise NotDrawn.new("deactivation before any message: 1.2026.3 refuses it, and 1.2026.8 and the parse accept it after a divider (decision K)")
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
      # pass makes room for it. A message with notes takes the tallest of
      # them and its arrow as its row, and centres the shorter ones in it
      # (`ArrowAndNoteBox`), but constrains its columns by the arrow alone
      # (`Step1Message.prepareMessage` uses `getArrowOnlyWidth`).
      private def layout : Nil
        @head_height = @boxes.max_of(&.height)
        @free_y = @head_height
        initial_life
        @events.each do |m|
          m.y = @free_y.to_f
          case m
          when NoteEv
            @free_y += m.height
            next
          when ExoEv
            @free_y += m.height
            constrain_exo(m)
            next
          when LifeEv
            prepare_life(m)
            next
          when RefEv
            @free_y += m.height
            constrain_ref(m)
            next
          when GapEv, DelayEv, DividerEv, NewpageEv
            @free_y += m.height
            next
          when GroupEv
            @free_y += 1 # `GROUPING_SPACE`
            m.y = @free_y.to_f
            @free_y += m.height
            next
          when ElseEv
            @free_y += 1
            next
          when TailEv
            m.header.end_y = @free_y.to_f # `setEndY`
            @free_y += 1                  # `GROUPING_SPACE`
            next
          end
          row = m.row_height
          # The reference pushes the arrow once per note, inside its loop
          # over them: two notes move it the whole difference.
          if m.creates?
            # `ArrowAndParticipant.getPreferredHeight`; the column is created
            # half way down the row. Notes push the `ArrowAndParticipant`,
            # which moves only the head: its arrow keeps its own row.
            aap = {m.height, @boxes[m.to].height}.max
            row = {row, aap}.max
            @boxes[m.to].create = m.y + row / 2.0
            m.head_dy = (row - aap) / 2.0 * m.notes.size
          else
            m.dy = (row - m.height) / 2.0 * m.notes.size
          end
          m.notes.each { |n| n.y = m.y + (row - n.height) / 2.0 }
          self_note_push(m) if m.self?
          @free_y += row + (m.activate_and_deactivate? ? 30 : 0)
          constrain_message(m)
        end
        # `DrawableSet.getTailHeight`: as tall as the head, or 1 with no footbox.
        # `getJustAfter`: an else is drawn down to the event after it.
        @events.each_with_index do |e, i|
          e.after = @events[i + 1]?.try(&.y) || 0.0 if e.is_a?(ElseEv)
        end
        @total_height = @free_y + (@diagram.footbox? ? @head_height : 1)
        take_constraints
        missing_space
      end

      @total_height = 0

      # `Step1Message.prepareMessage`'s constraint, against the bars as they
      # stand when the message is laid out -- its own `++` comes after it.
      # Between two columns: the arrow, plus the left column's bar reaching
      # right and the right column's reaching left. To oneself: the loop,
      # whose width already holds the bar, and the bar again.
      private def constrain_message(m : Msg) : Nil
        if m.self?
          i = slot(m.from)
          len = self_width(m) + seg_length(m.from, m.arrow_y)
          constrain(i, m.reverse_define? ? i - 1 : i + 1, len)
        else
          l, r = ends(m)
          len = m.width + @boxes[l].life.right_shift(m.arrow_y) + @boxes[r].life.left_shift(m.arrow_y)
          len += create_pad(m) if m.creates? # `getArrowOnlyWidth`
          constrain(slot(m.from), slot(m.to), len)
        end
      end

      # `Step1Abstract.createNoteBox`'s push for a note on a self-message:
      # `note right` past the loop, `note left` of a reversed one back by
      # it -- the loop's width when the message is laid out.
      private def self_note_push(m : Msg) : Nil
        w = self_width(m)
        m.notes.each do |n|
          n.dx = w if n.place.right? && !m.reverse_define?
          n.dx = -w if n.place.left? && m.reverse_define?
        end
      end

      # `DrawableSetInitializer.createDrawableSet`: one bar opened at the
      # body's top for each `activate` written before any message
      # (`Participant.incInitialLife`).
      private def initial_life : Nil
        @events.each do |e|
          next unless e.is_a?(LifeEv) && e.kind.activate? && e.initial?
          @boxes[e.col].life.add(true, @head_height.to_f)
        end
      end

      # The message's left and right columns, by centre.
      private def ends(m : Msg) : {Int32, Int32}
        @boxes[m.from].center < @boxes[m.to].center ? {m.from, m.to} : {m.to, m.from}
      end

      # `MessageSelfArrow.getPreferredWidth`: the loop, plus the bar it
      # leaves from.
      private def self_width(m : Msg) : Float64
        m.width + seg_length(m.from, m.arrow_y)
      end

      private def seg_length(col : Int32, y : Float64) : Float64
        a, b = seg(col, y)
        b - a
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

      # `DrawableSetInitializer.prepareMissingSpace`. Anything that starts
      # left of 0 pushes every column right by the overhang -- a note left
      # of the first column does. Whatever ends right of the last column
      # widens the canvas (`missingSpace2`). Text art is only as wide as
      # the cells drawn, so that width is seen through one thing alone: an
      # arrow to the right edge is drawn out to it (`@max_x`).
      #
      # An edge arrow to the right reaches its own width past its column:
      # the reference also lets it reach the RIGHT border as it stood
      # before the push (`setMaxX(freeX)`), but that can never exceed the
      # border, so it adds no overhang and is left out. The canvas is the
      # pushed border plus the overhang.
      private def missing_space : Nil
        free_x = @right
        missing1 = 0.0
        missing2 = 0.0
        @events.each do |ev|
          if ev.is_a?(DelayEv)
            # `prepareMissingSpace`'s own rule for delay text: half of what
            # it overhangs the canvas, on each side.
            over = ev.comp_width - free_x
            missing1 = {missing1, over / 2}.max
            missing2 = {missing2, over / 2}.max
            next
          end
          start, width = reach(ev)
          missing1 = -start if -start > missing1
          missing2 = start + width - free_x if start + width - free_x > missing2
        end
        push(0, missing1) if missing1 > 0
        @max_x = @right + missing2
      end

      @max_x = 0.0

      # Where an event starts and how far `prepareMissingSpace` takes it to
      # reach. An arrow: its preferred width or its span, whichever is more.
      # A note: its preferred width. An arrow with notes (`ArrowAndNoteBox`):
      # from its leftmost part, the arrow's width plus each note's, plus 5
      # for each note on the right (`NoteBox.getRightShift`, level 0).
      private def reach(ev : Event) : {Float64, Float64}
        case ev
        in NoteEv    then {start_x(ev), note_width(ev)}
        in ExoEv     then {start_x(ev), ev.width}
        in LifeEv    then ev.kind.destroy? ? {@boxes[ev.col].center - 1.5, 3.0} : {0.0, 0.0}
        in RefEv     then {ref_span(ev)[0], ev.comp_width.to_f}
        in GapEv     then {0.0, 0.0}
        in DelayEv   then {0.0, 0.0}
        in DividerEv then {0.0, ev.comp_width.to_f}
        in NewpageEv then {0.0, 2.0}
        in GroupEv
          lo = list_min(ev.list)
          {lo - InGroupList::MARGIN10, {ev.comp_width + 5.0, list_max(ev.list) - lo + 2 * InGroupList::MARGIN10}.max}
        in ElseEv then {list_min(ev.list) - InGroupList::MARGIN10, 1.0}
        in TailEv then {list_min(ev.list) - InGroupList::MARGIN10, 0.0}
        in Msg
          w = ev.self? ? self_width(ev) : {ev.width.to_f, actual_width(ev)}.max
          w += create_pad(ev) if ev.creates?
          start = start_x(ev)
          ev.notes.each do |n|
            shift = n.place.right? ? @boxes[n.p1].life.right_shift(ev.arrow_y) + 5 : 0.0
            w += note_width(n) + shift
            start = {start, start_x(n)}.min
          end
          {start, w}
        end
      end

      # `MessageArrow.getStartingX` (the left column's centre) and
      # `MessageSelfArrow.getStartingX`.
      private def start_x(m : Msg) : Float64
        if m.self?
          pos2 = seg(m.from, m.arrow_y)[1]
          # `STRICT_SELFMESSAGE_POSITION`: an activating loop starts 5 right.
          return m.reverse_define? ? pos2 - self_width(m) : pos2 + (m.activates? ? 5 : 0)
        end
        seg(ends(m)[0], m.arrow_y)[1]
      end

      # `MessageArrow.getActualWidth`: centre to centre.
      private def actual_width(m : Msg) : Float64
        a, b = seg(ends(m)[1], m.arrow_y)
        (b - a == 0 ? a : b - Life::BAR) - start_x(m)
      end

      # `DrawableSet.drawU22`: every event, the lifelines, heads and tails,
      # then every event again -- so arrows end up over the lifelines,
      # and a note blanks the lifeline inside it and marks where its
      # rules cross one.
      private def draw(area : CharArea) : Nil
        playground(area, false)
        @boxes.each { |b| draw_lifeline(area, b) unless shown(b).none? }
        @boxes.each { |b| draw_head(area, b, (@head_height - b.height).to_f, true) if shown(b).normal? }
        if @diagram.footbox?
          @boxes.each { |b| draw_head(area, b, (@total_height - @head_height - 1).to_f, false) unless shown(b).none? }
        end
        playground(area, true)
      end

      # `DrawableSet.drawPlaygroundU`: every column's bars, then every
      # event.
      private def playground(area : CharArea, foreground : Bool) : Nil
        @boxes.each { |b| draw_bars(area, b) }
        @events.each { |ev| draw_event(area, ev, foreground) }
      end

      private def draw_event(area : CharArea, ev : Event, foreground : Bool) : Nil
        case ev
        in Msg
          draw_msg(area, ev)
          draw_created_head(area, ev) if foreground && ev.creates?
          ev.notes.each { |n| draw_note(area, n) }
        in NoteEv    then draw_note(area, ev)
        in ExoEv     then draw_exo(area, ev)
        in LifeEv    then (draw_cross(area, ev) if ev.kind.destroy?)
        in RefEv     then draw_ref(area, ev)
        in GapEv     then nil
        in DelayEv   then draw_delay(area, ev)
        in DividerEv then draw_divider(area, ev)
        in NewpageEv then draw_newpage(area, ev)
        in GroupEv   then draw_group(area, ev)
        in ElseEv    then draw_else(area, ev)
        in TailEv    then nil
        end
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
        dy = m.self? ? m.self_dy : 0.0
        x = start_x(m)
        x += create_pad(m) if m.creates? && x >= @boxes[m.to].x
        g = Translated.new(area, x.to_i, (m.arrow_y + dy).to_i)
        return if m.hidden?
        m.self? ? draw_self(g, m) : draw_arrow(g, m)
      end

      # `ComponentTextArrow.drawU`.
      private def draw_arrow(g : Translated, m : Msg) : Nil
        rightward = @boxes[m.to].center > @boxes[m.from].center
        width = actual_width(m) - (m.creates? ? create_pad(m) : 0.0)
        draw_arrow_body(g, width.to_i, m.height, m.lines, m.dotted?, rightward, m.both?)
      end

      # `ComponentTextArrow.drawU` itself, for a message between columns or
      # to an edge: the shaft on the second row from the bottom, dotted on
      # its odd cells, its heads, and the label centred above.
      private def draw_arrow_body(g : Translated, width : Int32, height : Int32, lines : Array(String),
                                  dotted : Bool, rightward : Bool, both : Bool) : Nil
        y = height - 2
        g.h_line('─', y, 1, width)
        (1...width).step(2) { |i| g.draw(' ', i, y) } if dotted
        g.draw('>', width - 1, y) if rightward || both
        g.draw('<', 1, y) if !rightward || both
        g.strings(lines, (width - Width.display(lines)).tdiv(2), 0)
      end

      # `ComponentTextSelfArrow.drawU` -- the dotted form draws an ASCII
      # `|` even in Unicode text art, as the reference implementation does.
      private def draw_self(g : Translated, m : Msg) : Nil
        width = self_width(m).to_i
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
