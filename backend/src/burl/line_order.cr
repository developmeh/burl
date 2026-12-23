module Burl
  # The order of a note's lines after a merge, when both copies changed
  # the note (`Import::Pass#merge_rows`).
  #
  # It is decided from each copy's own sequence of lines and never from
  # their sort keys. Two copies of one note can number the same lines
  # differently: a pull and a sync write a note they take whole with new
  # keys (`Checkout.revert!`). A key from one copy then says nothing about
  # a line of the other, and comparing the two put the lines a person had
  # added together between the lines under them (plan 2622, LINEORDER).
  #
  # A line only one copy holds stays under the line it is under on that
  # copy, and lines one copy added together stay together. When the other
  # copy moved the line above it, it stays behind, under the nearest line
  # above that did not move.
  #
  # When both copies added at one place, what belongs to the line above
  # goes first: a row to its table, a nested line to its task or card. A
  # heading goes last, since every line after it would be under it: a card
  # added at the end of a lane stays above a lane the other copy added
  # there. An added run is cut at such a line, and only there. `depths`
  # reads this from each copy's own text.
  module LineOrder
    # Every line of `mine` and `theirs` once, in the merged order. `base`,
    # `mine` and `theirs` are the stable ids of each side's lines in its
    # own order. `theirs_lead`: the lines both copies hold keep theirs'
    # order, not mine's. `my_depths` and `their_depths` are each side's
    # `depths`; without them no run is cut.
    #
    # The answer is the same with `mine` and `theirs` exchanged and
    # `theirs_lead` flipped, so two copies that each merge the other end
    # with one order. Without that they would trade two orders forever.
    def self.merge(base : Array(String), mine : Array(String), theirs : Array(String),
                   theirs_lead : Bool = false,
                   my_depths : Hash(String, Int32) = {} of String => Int32,
                   their_depths : Hash(String, Int32) = {} of String => Int32) : Array(String)
      lead, other = theirs_lead ? {theirs, mine} : {mine, theirs}
      lead_depths, other_depths = theirs_lead ? {their_depths, my_depths} : {my_depths, their_depths}
      shared = lead.to_set & other.to_set
      rank = {} of String => Int32
      base.each_with_index { |id, i| rank[id] = i }
      still = unmoved(lead, other, shared)
      lead_runs = runs(lead, shared, shared)
      other_runs = runs(other, shared, still)
      order = [] of String
      held = lead.select { |id| shared.includes?(id) }
      waiting = [] of Piece
      ([nil] + held).each_with_index do |id, i|
        order << id if id
        theirs_here = waiting + pieces(other_runs[id]?, rank, other_depths)
        waiting = [] of Piece
        if (following = held[i]?) && !still.includes?(following)
          # The leading side moved a line to this place. A heading goes
          # under it, or that line would change its lane or section.
          waiting, theirs_here = theirs_here.partition { |piece| piece.depth < 0 } # rule:movedin
        end
        place(order, pieces(lead_runs[id]?, rank, lead_depths), theirs_here)
      end
      order
    end

    # How deep each line of one copy hangs on the line above it, by id. 0 is
    # a line that stands alone; a row under a row and an indented line are
    # deeper, and a heading is below 0, the more so the higher its level. A
    # blank line right above a heading counts as part of it. Inside a code
    # fence every line is 0, since a `#` or an indent there is only text.
    def self.depths(lines : Array({String, String})) : Hash(String, Int32)
      found = {} of String => Int32
      fence = nil.as(String?)
      above = ""
      lines.each do |(id, text)|
        mark = text.lstrip[/\A(?:`{3,}|~{3,})/]?
        if open = fence
          fence = nil if mark && mark.starts_with?(open) && text.strip == mark
          depth = 0
        else
          fence = mark
          depth = depth_under(above, text)
        end
        found[id] = depth
        above = text
      end
      below = 0
      lines.reverse_each do |(id, text)|
        found[id] = below if text.blank? && below < 0
        below = found[id]
      end
      found
    end

    TABLE_DEPTH = 1000

    private def self.depth_under(above : String, text : String) : Int32
      if marks = text[/\A\#{1,6}(?=\s)/]?
        marks.size - 10
      elsif text.lstrip.starts_with?('|') && above.lstrip.starts_with?('|')
        TABLE_DEPTH
      elsif text.blank? || above.blank?
        0
      else
        text.each_char.take_while(&.ascii_whitespace?).sum { |c| c == '\t' ? 4 : 1 }
      end
    end

    # Lines of one run that stay together. `rank` is the place in base of
    # the line it ends with, `run` the first line of the run it was cut from.
    private record Piece, ids : Array(String), rank : Int32, depth : Int32, run : String do
      def sort_key : {Int32, Int32, String}
        {rank, -depth, run}
      end
    end

    # The lines of `side` the other copy lacks, by the line of `anchors`
    # above them, or by nil when there is none.
    private def self.runs(side : Array(String), shared : Set(String), anchors : Set(String)) : Hash(String?, Array(String))
      found = {} of String? => Array(String)
      above = nil.as(String?)
      side.each do |id|
        if anchors.includes?(id)
          above = id
        elsif !shared.includes?(id)
          (found[above] ||= [] of String) << id
        end
      end
      found
    end

    # The most lines of `shared` that stand in one order on both copies; the
    # rest are the moved ones. A longest increasing run of `other`'s places
    # in `lead`, found by keeping, for each length, the run that ends lowest.
    private def self.unmoved(lead : Array(String), other : Array(String), shared : Set(String)) : Set(String)
      place = {} of String => Int32
      lead.each_with_index { |id, i| place[id] = i }
      common = other.select { |id| shared.includes?(id) }
      ends = [] of Int32
      before = Array(Int32?).new(common.size, nil)
      common.each_with_index do |id, i|
        at = ends.bsearch_index { |e, _| place[common[e]] >= place[id] } || ends.size
        before[i] = ends[at - 1] if at > 0
        at == ends.size ? (ends << i) : (ends[at] = i)
      end
      kept = Set(String).new
      at = ends.last?
      while at
        kept << common[at]
        at = before[at]
      end
      kept
    end

    # Appends what each copy alone holds at one place. A line of base's here
    # was deleted on the other copy, and the lines that copy added here stand
    # in for it, so they go under it. Of the lines added here the deeper go
    # first, and between two as deep, those of the copy whose run has the
    # lower first id: a stable id starts with the time it was made, and it is
    # the same on both computers.
    private def self.place(order : Array(String), lead : Array(Piece), other : Array(Piece)) : Nil
      until lead.empty? && other.empty?
        from = lead.empty? || (!other.empty? && other.first.sort_key < lead.first.sort_key) ? other : lead
        order.concat(from.shift.ids)
      end
    end

    # `run` cut after each line of base's in it, and the added lines under
    # the last of those before each line less deep than all above it.
    private def self.pieces(run : Array(String)?, rank : Hash(String, Int32), depths : Hash(String, Int32)) : Array(Piece)
      cut = [] of Piece
      return cut unless run
      from = 0
      run.each_with_index do |id, i|
        next unless at = rank[id]?
        cut << Piece.new(run[from..i], at, 0, run[from])
        from = i + 1
      end
      added = run[from..]
      return cut if added.empty?
      first = added.first
      ids = [] of String
      depth = depths[first]? || 0
      added.each do |id|
        here = depths[id]? || 0
        if here < depth # rule:cutdepth
          cut << Piece.new(ids, Int32::MAX, depth, first)
          ids = [] of String
          depth = here
        end
        ids << id
      end
      cut << Piece.new(ids, Int32::MAX, depth, first)
    end
  end
end
