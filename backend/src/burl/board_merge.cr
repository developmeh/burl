require "burl-md"

module Burl
  # Plan 1009, slice 17 (BOARD-MOVE-MERGE): what an import does for a
  # headings board that both copies rearranged.
  #
  # A card moved to another lane is a move of its lines and no edit to
  # their text. The import keeps one line order per note (#357), so when
  # both copies moved lines, home's order stood and the copy's moves were
  # set aside, whether or not they touched the same card. This tier runs
  # before the line tiers in `Import::Pass#merge_rows`, as `TableRemap`
  # does for a table, and decides the order card by card and lane by
  # lane:
  #
  # - A lane order one copy changed is taken. When both changed it
  #   differently, home's stands and the note is reported as declined,
  #   as two different line orders are.
  # - A card sits in the lane its own copy put it in. When both copies
  #   moved it, to different lanes, it stays in home's lane and the pair
  #   is returned as a `Conflict` for a person to settle.
  # - A card's place inside a lane is decided as a lane order is, over
  #   the cards both copies still hold there.
  # - A line only the copy has goes after the line above it on the copy
  #   that is still in the same lane, so a card added under a lane stays
  #   in that lane when home moved its neighbor away.
  # - A lane only the copy has goes after the lane above it on the copy,
  #   under every card that lane ends with.
  #
  # ## When the tier stands aside
  #
  # It stands aside, leaving the note to today's order rule, unless every
  # change either copy made to the note's order is one it can explain with
  # lane and card moves. It tests that by merging each copy alone onto
  # base: the result must be that copy's own order. A copy that also moved
  # a table row, a paragraph or a line between boards fails the test, and
  # so does a lane only the copy has with a card moved into it.
  module BoardMerge
    # One line of a note: its stable id and its text.
    alias Line = {String, String}

    # A card both copies moved to different lanes. Each lane is its
    # heading line's stable id, which names a lane when two share a name.
    record Conflict, card : String, base_lane : String?, mine_lane : String, theirs_lane : String

    class Plan
      # The note's lines in the order the merge ends with, home's and the
      # copy's together; nil when the tier did not apply.
      property order : Array(String)? = nil
      getter conflicts = [] of Conflict
      # Whether home's lane order or a card's place in a lane was kept
      # over the copy's.
      property declined = false
    end

    # A card, or a loose line (the lane's heading, a blank, prose), as
    # one block of a lane's lines. A card's block runs from its checkbox
    # to its last nested line.
    private record Item, ids : Array(String), card : Bool

    private record Lane, id : String, items : Array(Item)

    # A board's lines from its heading to the last line of its last lane,
    # split into the lines above the first lane and the lanes.
    private record Board, heading : String, pre : Array(String), lanes : Array(Lane) do
      def ids : Array(String)
        pre + lanes.flat_map { |l| l.items.flat_map(&.ids) }
      end

      def lane(id : String) : Lane?
        lanes.find { |l| l.id == id }
      end

      # card id => lane id.
      def card_lanes : Hash(String, String)
        found = {} of String => String
        lanes.each { |l| l.items.each { |i| found[i.ids.first] = l.id if i.card } }
        found
      end
    end

    # What `plan` computed for one board.
    private record Arranged, ids : Array(String), conflicts : Array(Conflict), declined : Bool

    def self.plan(base : Array(Line), mine : Array(Line), theirs : Array(Line)) : Plan
      result = Plan.new
      return result if base.empty? || theirs.empty?
      base_ids = base.map(&.[0])
      their_ids = theirs.map(&.[0])
      mine_ids = mine.map(&.[0])
      shared = base_ids.to_set & mine_ids.to_set & their_ids.to_set
      return result if shared.size < 2
      # Nothing to decide when the copy kept base's order.
      return result if their_ids.select { |id| shared.includes?(id) } == base_ids.select { |id| shared.includes?(id) }

      merged = merge_all(base, mine, theirs)
      return result unless merged
      order, conflicts, declined = merged

      # Each copy alone, merged onto an untouched base, must come out as
      # that copy: otherwise it changed something this tier does not
      # carry, and the note keeps today's rule.
      from_theirs = merge_all(base, base, theirs)
      return result unless from_theirs && explains?(from_theirs[0], their_ids)
      from_mine = merge_all(base, mine, base)
      return result unless from_mine && explains?(from_mine[0], mine_ids)

      result.order = order
      result.conflicts.concat(conflicts)
      result.declined = declined
      result
    end

    # *order* with the ids *side* does not hold taken out is *side*.
    private def self.explains?(order : Array(String), side : Array(String)) : Bool
      held = side.to_set
      order.select { |id| held.includes?(id) } == side
    end

    # The merged order of every line of *mine* and *theirs*, with the
    # conflicts and whether an order was declined; nil when a board
    # cannot be merged (a card moved into a lane home does not have).
    private def self.merge_all(base : Array(Line), mine : Array(Line),
                               theirs : Array(Line)) : {Array(String), Array(Conflict), Bool}?
      base_boards = read(base)
      mine_boards = read(mine)
      their_boards = read(theirs)
      handled = mine_boards.keys.select { |h| base_boards.has_key?(h) && their_boards.has_key?(h) }
      return nil if handled.empty?

      order = mine.map(&.[0])
      conflicts = [] of Conflict
      declined = false
      handled.each do |heading|
        b, m, t = base_boards[heading], mine_boards[heading], their_boards[heading]
        arranged = arrange(b, m, t) || return nil
        conflicts.concat(arranged.conflicts)
        declined ||= arranged.declined
        # Home's lines of the board are one run; the board's lines go back
        # in that run, in the merged order.
        region = m.ids.to_set
        at = order.index! { |id| region.includes?(id) }
        rest = order.reject { |id| region.includes?(id) }
        order = rest[0, at] + arranged.ids + rest[at..]
      end
      place_theirs_only(order, mine.map(&.[0]).to_set, theirs, their_boards, mine_boards, handled)
      {order, conflicts, declined}
    end

    # Every board of *lines* that is the headings form with at least one
    # lane, by its heading line's stable id.
    private def self.read(lines : Array(Line)) : Hash(String, Board)
      found = {} of String => Board
      return found if lines.any? { |l| l[1].includes?('\n') }
      ids = lines.map(&.[0])
      body = lines.map(&.[1]).join('\n')
      BurlMd.boards(body).each do |board|
        next unless board.headings?
        next if board.columns.empty?
        pre = ids[board.line...board.columns.first.line.not_nil!]
        lanes = board.columns.map_with_index do |column, k|
          from = column.line.not_nil!
          to = board.columns[k + 1]?.try(&.line.not_nil!.pred) || column.last.not_nil!
          items = [] of Item
          at = from
          while at <= to
            card = column.cards.find { |c| c.line == at }
            if card
              items << Item.new(ids[at..card.last], true)
              at = card.last + 1
            else
              items << Item.new([ids[at]], false)
              at += 1
            end
          end
          Lane.new(ids[from], items)
        end
        found[ids[board.line]] = Board.new(ids[board.line], pre, lanes)
      end
      found
    end

    # One board's lines in the merged order, or nil.
    private def self.arrange(base : Board, mine : Board, theirs : Board) : Arranged?
      declined = false
      conflicts = [] of Conflict
      shared_lanes = (base.lanes.map(&.id).to_set & mine.lanes.map(&.id).to_set & theirs.lanes.map(&.id).to_set)
      mine_lane_ids = mine.lanes.map(&.id)

      lane_ids = mine_lane_ids.dup
      case order_choice(base.lanes.map(&.id), mine_lane_ids, theirs.lanes.map(&.id), shared_lanes)
      when :theirs
        lane_ids = refill(lane_ids, theirs.lanes.map(&.id).select { |id| shared_lanes.includes?(id) }, shared_lanes)
      when :declined
        declined = true
      end

      base_cards = base.card_lanes
      mine_cards = mine.card_lanes
      their_cards = theirs.card_lanes
      landed = {} of String => String
      mine_cards.each do |card, mine_lane|
        base_lane = base_cards[card]?
        their_lane = their_cards[card]?
        next unless base_lane && their_lane
        mine_moved = mine_lane != base_lane
        their_moved = their_lane != base_lane
        if their_moved && !mine_moved
          return nil unless mine_lane_ids.includes?(their_lane)
          landed[card] = their_lane
        elsif their_moved && mine_moved && their_lane != mine_lane
          conflicts << Conflict.new(card, base_lane, mine_lane, their_lane)
        end
      end

      ids = mine.pre.dup
      lane_ids.each do |id|
        lane = mine.lane(id).not_nil!
        items = lane.items.reject { |i| i.card && landed.has_key?(i.ids.first) }
        their_lane = theirs.lane(id)
        base_lane = base.lane(id)
        if their_lane && base_lane
          order_declined = reorder_cards!(items, base_lane, their_lane, landed)
          declined ||= order_declined
        end
        # Cards that arrive from the copy, in the copy's order of this lane.
        arrivals = landed.select { |_, to| to == id }.keys
        if their_lane && !arrivals.empty?
          cards_above = [] of String
          their_lane.items.each do |item|
            next unless item.card
            card = item.ids.first
            if arrivals.includes?(card)
              unit = mine.lanes.flat_map(&.items).find! { |i| i.card && i.ids.first == card }
              after = cards_above.reverse.find { |c| items.any? { |i| i.card && i.ids.first == c } }
              at = after ? items.index! { |i| i.card && i.ids.first == after } + 1 : 1
              items.insert(at, unit)
            end
            cards_above << card
          end
        end
        ids.concat(items.flat_map(&.ids))
      end
      Arranged.new(ids, conflicts, declined)
    end

    # :theirs when the copy reordered *ids* and home did not, :declined
    # when both did, differently, else :mine. Over the ids all three hold.
    private def self.order_choice(base : Array(String), mine : Array(String), theirs : Array(String),
                                  among : Set(String)) : Symbol
      b = base.select { |id| among.includes?(id) }
      m = mine.select { |id| among.includes?(id) }
      t = theirs.select { |id| among.includes?(id) }
      return :mine if t == b || m == t
      m == b ? :theirs : :declined
    end

    # *current* with the places of *among* refilled in *wanted*'s order.
    private def self.refill(current : Array(String), wanted : Array(String), among : Set(String)) : Array(String)
      queue = wanted.dup
      current.map { |id| among.includes?(id) ? queue.shift : id }
    end

    # Puts the cards of *items* both copies still hold in this lane in the
    # copy's order when only the copy reordered them. True when both did,
    # differently, and home's order stayed.
    private def self.reorder_cards!(items : Array(Item), base : Lane, theirs : Lane,
                                    landed : Hash(String, String)) : Bool
      mine_ids = items.select(&.card).map(&.ids.first)
      common = mine_ids.to_set & base.items.select(&.card).map(&.ids.first).to_set &
               theirs.items.select(&.card).map(&.ids.first).to_set
      return false if common.size < 2
      b = base.items.select(&.card).map(&.ids.first).select { |c| common.includes?(c) }
      t = theirs.items.select(&.card).map(&.ids.first).select { |c| common.includes?(c) }
      m = mine_ids.select { |c| common.includes?(c) }
      case order_choice(b, m, t, common)
      when :theirs
        by_card = items.select(&.card).index_by(&.ids.first)
        wanted = refill(m, t, common)
        queue = wanted.dup
        items.map! { |i| i.card && common.includes?(i.ids.first) ? by_card[queue.shift] : i }
        false
      when :declined
        true
      else
        false
      end
    end

    # Puts each line only the copy has after the nearest line above it on
    # the copy that the merged order holds, in the same lane when it is in
    # a lane, and after its card's lines when it is nested under a card.
    private def self.place_theirs_only(order : Array(String), mine_ids : Set(String), theirs : Array(Line),
                                       their_boards : Hash(String, Board), mine_boards : Hash(String, Board),
                                       handled : Array(String)) : Nil
      their_ids = theirs.map(&.[0])
      lane_of = {} of String => Lane
      unit_of = {} of String => Array(String)
      handled.each do |heading|
        their_boards[heading].lanes.each do |lane|
          lane.items.each do |item|
            item.ids.each { |id| lane_of[id] = lane }
            item.ids.each { |id| unit_of[id] = item.ids } if item.card
          end
        end
      end
      mine_units = {} of String => Array(String)
      handled.each do |heading|
        mine_boards[heading].lanes.each { |l| l.items.each { |i| i.ids.each { |id| mine_units[id] = i.ids } if i.card } }
      end
      headings = Set(String).new
      handled.each do |heading|
        mine_boards[heading].lanes.each { |l| headings << l.id }
        their_boards[heading].lanes.each { |l| headings << l.id }
      end
      blank = theirs.compact_map { |(id, text)| id if text.blank? }.to_set
      placed = order.to_set
      their_ids.each_with_index do |id, at|
        next if placed.includes?(id)
        above = at.zero? ? nil : their_ids[at - 1]
        spot =
          if above.nil?
            0
          elsif (unit = unit_of[id]?) && unit.first != id
            order.index!(above) + 1
          elsif (lane = lane_of[id]?) && lane.id == id
            heading = handled.find! { |h| their_boards[h].lane(id) }
            heading_spot(order, their_ids, at, their_boards[heading], mine_boards[heading], headings, blank)
          elsif lane
            lane_spot(order, their_ids, at, lane, headings, mine_units)
          else
            order.index(above).try(&.+(1)) || 0
          end
        order.insert(spot, id)
        placed << id
      end
    end

    # Where a lane heading only the copy has goes: under the lane above it
    # on the copy, after the last card or line that lane has in the merged
    # order, so no card home put there ends up in the new lane. Blank lines
    # after the last card stay under the new lane when the copy added it
    # above them. A lane the copy put first goes above every other lane.
    private def self.heading_spot(order : Array(String), their_ids : Array(String), at : Int32, theirs : Board,
                                  mine : Board, headings : Set(String), blank : Set(String)) : Int32
      board = theirs.ids.to_set | mine.ids.to_set
      k = theirs.lanes.index! { |l| l.id == their_ids[at] }
      theirs.lanes[0, k].reverse_each do |lane|
        in_lane = lane_members(order, lane, headings)
        next if in_lane.empty?
        above = (at - 1).downto(0).find { |i| in_lane.includes?(their_ids[i]) }
        last = order.rindex { |id| in_lane.includes?(id) && board.includes?(id) && !blank.includes?(id) }
        return {above ? order.index!(their_ids[above]) : 0, last || 0}.max + 1
      end
      mine.lanes.min_of { |l| order.index!(l.id) }
    end

    # Just after the nearest line above *at* on the copy that is in
    # *lane* of the merged order, past the rest of its card.
    private def self.lane_spot(order : Array(String), their_ids : Array(String), at : Int32, lane : Lane,
                               headings : Set(String), mine_units : Hash(String, Array(String))) : Int32
      in_lane = lane_members(order, lane, headings)
      (at - 1).downto(0) do |k|
        id = their_ids[k]
        next unless in_lane.includes?(id)
        unit = mine_units[id]?
        last = unit ? unit.select { |u| in_lane.includes?(u) }.max_of { |u| order.index!(u) } : order.index!(id)
        return last + 1
      end
      order.index!(lane.id) + 1
    end

    # The lines of *order* from *lane*'s heading up to the next lane's.
    private def self.lane_members(order : Array(String), lane : Lane, headings : Set(String)) : Set(String)
      from = order.index(lane.id) || return Set(String).new
      found = Set(String).new
      order[from..].each_with_index do |id, k|
        break if k > 0 && headings.includes?(id)
        found << id
      end
      found
    end
  end
end
