module PlantUML
  module Txt
    class Classic
      # The span a group frame encloses: `InGroupableList`. Its members are
      # every column, event and inner group laid out while it was open
      # (`InGroupablesStack.addElement` adds to every open list).
      class InGroupList
        MARGIN5  =  5
        MARGIN10 = 10

        alias Member = Int32 | Msg | ExoEv | NoteEv | RefEv | ElseEv | InGroupList

        getter members = [] of Member
        property min_width = 0.0
        # `changeHack2`: the widths of the notes on the group's `end`. The
        # span reaches past them, and the frame stops short of them.
        property hack2 = 0.0

        def add(m : Member) : Nil
          @members << m
        end
      end

      # `GroupingGraphicalElementHeader`, drawn with
      # `ComponentTextGroupingHeader`: the frame, from its row down to the
      # group's `end`. Its strings are the kind and the label -- or, for
      # `group`, the label alone (`group` when there is none), or both
      # parts of `group X [Y]` -- and a missing label is still a line.
      class GroupEv
        getter lines : Array(String?)
        getter list : InGroupList
        property y = 0.0
        property end_y = 0.0
        # Notes on the group's `end` (`GroupingLeaf.addNote`), which
        # `prepareGroupingLeaf` hands to the header (`addNotes`).
        getter notes = [] of NoteEv
        # `GroupingStart.isParallel`: `par2`, or `&` before the group. Its
        # frame is not drawn and it opens a frontier bar.
        getter? parallel : Bool
        # `GroupingLeaf.isParallel`: `par2` alone, so only a `par2`'s else
        # and end restore and close the bar -- an `&` group's stays open.
        getter? par2 : Bool

        def initialize(@lines, @list, @parallel = false, @par2 = false)
        end

        # `getPreferredWidth`: the header, its notes, and 5.
        def preferred_width : Float64
          comp_width + @notes.sum(0.0, &.comp_width) + 5.0
        end

        def height : Int32
          @lines.size + 1
        end

        def comp_width : Int32
          Width.display(@lines.map { |l| l || "" }) + 2
        end
      end

      # `GroupingGraphicalElementElse` with `ComponentTextGroupingElse`.
      class ElseEv
        getter label : String?
        getter list : InGroupList
        property y = 0.0
        # The y of the event just after it (`getJustAfter`); 0 if none.
        property after = 0.0
        # A `par2`'s branch: no height, and not drawn.
        getter? par2 : Bool

        def initialize(@label, @list, @par2 = false)
        end
      end

      # `GroupingGraphicalElementTail`: no height, nothing drawn; it sets
      # its header's end.
      class TailEv
        getter list : InGroupList
        getter header : GroupEv
        property y = 0.0

        def initialize(@list, @header)
        end
      end

      # `InGroupablesStack.addElement`: an event, and the columns it names,
      # join every group open.
      private def enclose(e : InGroupList::Member, *cols) : Nil
        @open.each do |(_, list)|
          list.add(e)
          cols.each { |c| list.add(c) }
        end
      end

      private def add_else(el : GroupElse) : Nil
        header, list = @open.last
        e = ElseEv.new(el.label, list, header.par2?)
        @events << e
        enclose(e)
      end

      private def close_group : GroupEv
        header, list = @open.pop
        @events << TailEv.new(list, header)
        header
      end

      # `GroupingGraphicalElementHeader.addNotes`.
      private def add_end_note(header : GroupEv, n : NoteEv) : Nil
        header.notes << n
        header.list.hack2 += n.comp_width
      end

      # `prepareGroupingStart` and `InGroupablesStack.addList`: the new
      # group's span joins every group already open.
      private def open_group(g : GroupStart) : Nil
        list = InGroupList.new
        lines = group_lines(g)
        # `isPar2GroupStart` compares the title: `group par2[x]` is one too.
        par2 = g.kind.par2? || (g.kind.group? && !g.secondary_label.nil? && lines[0] == "par2")
        header = GroupEv.new(lines, list, g.parallel? || par2, par2)
        @open.each { |(_, outer)| outer.add(list) }
        @open << {header, list}
        list.min_width = header.comp_width + 5.0 # `setMinWidth`
        @events << header
      end

      private def group_lines(g : GroupStart) : Array(String?)
        unless g.kind.group?
          return [g.kind.keyword, g.label] of String?
        end
        label = g.label
        unless g.secondary_label
          return ["group"] of String? if label.nil? || label.empty?
          return [label] of String?
        end
        # `CommandGrouping`'s TRAILING_BRACKET_CONTENT_PATTERN on the comment
        # as written: the title keeps the space before `[` (`group A [B]` is
        # titled "A ").
        comment = g.source.strip.sub(/\A\S+/, "").sub(/\A(?:\s*#\w+){0,2}/, "").lstrip
        if m = comment.match(/\A(.*\[\[.*\]\].*?|.*?)\[(.*)\]\z/)
          return [m[1], m[2]] of String?
        end
        [label, g.secondary_label] of String?
      end

      # `InGroupableList.getMinX`: the leftmost member's left, less 5 (10
      # for an inner group); 3 to the right of an edge arrow from the left.
      # An `else` is not counted. With no members, 15 past the first
      # column's box.
      private def list_min(l : InGroupList) : Float64
        members = l.members.reject(ElseEv)
        return InGroupList::MARGIN10 + InGroupList::MARGIN5 + @boxes.first.x if members.empty?
        low = members.min_of { |m| member_min(m) }
        edges = members.select { |m| member_min(m) == low }.map { |m| min_edge(m, low) }.uniq!
        untied!(edges)
        edges.first
      end

      private def min_edge(m : InGroupList::Member, v : Float64) : Float64
        case m
        when ExoEv       then m.kind.left_border? && m.notes.empty? ? v + 3 : v - InGroupList::MARGIN5
        when InGroupList then v - InGroupList::MARGIN10
        else                  v - InGroupList::MARGIN5
        end
      end

      # `InGroupableList` keeps its members in a `HashSet` and takes the
      # first extreme one it meets, so when two members tie and their
      # margins differ, 1.2026.3 picks one by Java identity hash order.
      # That cannot be reproduced, so the text art refuses it.
      private def untied!(edges : Array(Float64)) : Nil
        return if edges.size == 1
        raise NotDrawn.new("a group edge tied between members with different margins (1.2026.3 picks one in HashSet order)")
      end

      # `InGroupableList.getMaxX`: the rightmost member's right, plus 5 (10
      # for an inner group); 3 short for an edge arrow to the right; and
      # never narrower than the header asks.
      private def list_max(l : InGroupList) : Float64
        min = list_min(l)
        max = if l.members.empty?
                InGroupList::MARGIN10 + InGroupList::MARGIN5 + l.min_width
              else
                high = l.members.max_of { |m| member_max(m) }
                edges = l.members.select { |m| member_max(m) == high }.map { |m| max_edge(m, high) }.uniq!
                untied!(edges)
                edges.first
              end
        (max - min < l.min_width ? min + l.min_width : max) + l.hack2
      end

      private def max_edge(m : InGroupList::Member, v : Float64) : Float64
        case m
        when ExoEv       then m.kind.left_border? || !m.notes.empty? ? v + InGroupList::MARGIN5 : v - 3
        when InGroupList then v + InGroupList::MARGIN10
        else                  v + InGroupList::MARGIN5
        end
      end

      private def member_min(m : InGroupList::Member) : Float64
        case m
        in Int32       then @boxes[m].x
        in Msg         then msg_min(m)
        in ExoEv       then m.notes.empty? ? start_x(m) : exo_reach(m)[0]
        in NoteEv      then start_x(m)
        in RefEv       then ref_span(m)[0] - m.left_width
        in ElseEv      then list_min(m.list) - InGroupList::MARGIN10
        in InGroupList then list_min(m)
        end
      end

      private def member_max(m : InGroupList::Member) : Float64
        case m
        in Int32       then @boxes[m].max_x
        in Msg         then msg_max(m)
        in ExoEv       then m.notes.empty? ? end_x(m, 0.0) : exo_reach(m).sum
        in NoteEv      then start_x(m) + note_width(m)
        in RefEv       then ref_span(m)[1] + m.right_width
        in ElseEv      then list_min(m.list) - InGroupList::MARGIN10 + 1
        in InGroupList then list_max(m)
        end
      end

      # A message's span as `MessageArrow`, `MessageSelfArrow` or, with
      # notes, `ArrowAndNoteBox` gives it.
      private def msg_min(m : Msg) : Float64
        return reach(m)[0] unless m.notes.empty?
        start_x(m)
      end

      private def msg_max(m : Msg) : Float64
        unless m.notes.empty?
          s, w = reach(m)
          return s + w
        end
        return start_x(m) + self_width(m) if m.self?
        start_x(m) + actual_width(m)
      end

      # `GroupingGraphicalElementHeader.drawInternalU`.
      private def draw_group(area : CharArea, e : GroupEv) : Nil
        return unless e.end_y > 0
        return if e.parallel?
        x1 = list_min(e.list)
        x2 = list_max(e.list) - e.list.hack2
        g = Translated.new(area, x1.to_i, e.y.to_i)
        w = (x2 - x1).to_i
        h = (e.end_y - e.y).to_i
        text = e.lines[0] || ""
        len = text.to_utf16.size
        g.h_line('═', 0, 1, w - 1, '│', '╪')
        g.string(text.upcase + "  /", 2, 1)
        g.h_line('─', 2, 1, len + 4)
        g.v_line('║', 0, 1, h - 1)
        g.v_line('║', w - 1, 1, h - 1)
        g.draw('╟', 0, 2)
        "╤│┘".each_char_with_index { |c, i| g.draw(c, len + 4, i) }
        g.draw('╔', 0, 0)
        g.draw('╗', w - 1, 0)
        g.h_line('═', h - 1, 1, w - 1, '│', '╪')
        g.draw('╚', 0, h - 1)
        g.draw('╝', w - 1, h - 1)
        if e.lines.size > 1 && (comment = e.lines[1])
          g.string(comment, len + 7, 1)
        end
        # Each note at the frame's right edge, from the header's top, in its
        # own preferred size -- every one at the same place.
        e.notes.each { |n| draw_note_box(area, x2.to_i, e.y.to_i, n.comp_width, n) }
      end

      # `GroupingGraphicalElementElse.drawInternalU`: drawn only when the
      # event after it is lower.
      private def draw_else(area : CharArea, e : ElseEv) : Nil
        return unless e.after - e.y > 0
        return if e.par2?
        x1 = list_min(e.list)
        w = (list_max(e.list) - e.list.hack2 - x1).to_i
        g = Translated.new(area, x1.to_i, e.y.to_i)
        e.label.try { |l| g.string("[" + l + "]", 2, 0) }
        g.draw('╠', 0, -1)
        g.draw('╣', w - 1, -1)
        g.h_line('═', -1, 1, w - 1, '│', '╪')
      end
    end
  end
end
