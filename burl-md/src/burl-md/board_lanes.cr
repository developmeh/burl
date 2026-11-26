require "./board"

module BurlMd
  module Boards
    # --- the headings form's moves (plan 1009 slice 16) ---------------------
    #
    # Every drop on a headings board moves lines and rewrites none (Paul,
    # 2026-11-01, REVIEW 1100 item 4: "As drawn: every drop moves lines,
    # none is rewritten"), so each line keeps its identity and a remark on
    # a card goes with it. Each move is read back, as the col: form's are,
    # and refused unless the board then reads as asked.

    # The block move that puts *card* into lane *lane*, just above
    # *before* there, or after the lane's last card when *before* is nil,
    # or after the last written line of an empty lane. A card dropped
    # above a card under a prose sub-heading goes just above that card,
    # under the prose heading (Paul, 2026-11-01, REVIEW 1119 item 1: "A:
    # right above that card"). Nil when the card is already there. A lane
    # is known by its heading's line, never by its name, which two lanes
    # can share (burl-support's H1; burl-coordinator, 2026-11-01).
    def self.move_to_lane(body : String, board : Board, card : Card, lane : Column, before : Card?) : Shift?
      headings!(board)
      to = board.columns.index { |c| c.line == lane.line } || raise Error.new("that lane is not on this board")
      target = board.columns[to]
      if before && target.cards.none? { |k| k.line == before.line }
        raise Error.new("a card is placed above a card of the lane it goes to")
      end
      return nil if before && before.line == card.line
      lines = body.split('\n')
      [card, before].each do |c|
        next unless c
        unless lines[c.line]? == c.raw
          raise Stale.new("line #{c.line} has changed since the board was read")
        end
      end
      expected = board.columns.map { |c| c.cards.reject { |k| k.line == card.line }.map(&.raw) }
      if expected.sum(&.size) == board.columns.sum(&.cards.size)
        raise Error.new("this card is on no lane of this board")
      end
      order = target.cards.reject { |k| k.line == card.line }
      at = before ? order.index! { |k| k.line == before.line } : order.size
      expected[to].insert(at, card.raw)
      return nil if expected == board.columns.map(&.cards.map(&.raw))
      dest =
        if before
          before.line
        elsif last = order.last?
          last.last + 1
        else
          trim(target.last.not_nil!, target.line.not_nil!, lines) + 1
        end
      block_first, block_last = with_one_blank(lines, card, before.nil?)
      shift = block_shift(block_first, block_last, dest)
      moved = Boards.shift(lines, shift).join('\n')
      prose_kept!(body, moved, shift, 0)
      after = read(moved).find { |b| b.line == board.line }
      unless after && after.columns.map(&.cards.map(&.raw)) == expected &&
             after.columns[to].cards.find { |k| k.raw == card.raw }.try(&.subtasks) == card.subtasks
        raise Error.new("that move would not read back: moved there, the card would not stay where it was put")
      end
      shift
    end

    # *card*'s lines, with one of the blank lines beside it when it has one
    # on each side: the card spaced a loose list, so taking it out must take
    # one blank with it, or the lines either side are left two blanks apart
    # (burl-support, 2026-11-01, on lane-boardheadings). The blank that goes
    # is the one its new place wants: the one above when it is dropped last
    # in a lane, the one below when it is dropped above another card. A card
    # with no blank on one side moves alone, as it always did.
    private def self.with_one_blank(lines : Array(String), card : Card, last_in_lane : Bool) : {Int32, Int32}
      above = card.line - 1
      below = card.last + 1
      if above >= 0 && below < lines.size && lines[above].strip.empty? && lines[below].strip.empty?
        last_in_lane ? {above, card.last} : {card.line, below}
      else
        {card.line, card.last}
      end
    end

    # The block move that puts lane *lane*, its heading and every line up
    # to the next lane, just above lane *before*, or after the last lane
    # when *before* is nil (frame headings-column-drag). Its prose
    # sub-headings go with it. Nil when the lanes are already so ordered.
    def self.move_lane(body : String, board : Board, lane : Column, before : Column?) : Shift?
      unless board.headings?
        raise Error.new("a list board's columns are ordered by the heading's list, not by moving lines")
      end
      unless board.columns.any? { |c| c.line == lane.line }
        raise Error.new("that lane is not on this board")
      end
      return nil if before && before.line == lane.line
      order = board.columns.reject { |c| c.line == lane.line }
      at = before ? (order.index { |c| c.line == before.line } || raise Error.new("that lane is not on this board")) : order.size
      order.insert(at, lane)
      return nil if order.map(&.line) == board.columns.map(&.line)
      lines = body.split('\n')
      [lane, before].each do |c|
        next unless c
        unless lines[c.line.not_nil!]? == c.raw
          raise Stale.new("line #{c.line} has changed since the board was read")
        end
      end
      dest = before ? before.line.not_nil! : board.columns.last.last.not_nil! + 1
      shift = block_shift(lane.line.not_nil!, lane.last.not_nil!, dest)
      moved = Boards.shift(lines, shift).join('\n')
      prose_kept!(body, moved, shift, 0)
      after = read(moved).find { |b| b.line == board.line }
      # Since `.prose_kept!`, no known body reaches the raise below: a lane
      # block that would not read back changes a line outside it first.
      # Removing it survives every spec (lane-boardheadings' mutant M14,
      # killed before that check existed). A guard, not a tested arm.
      unless after && after.columns.map { |c| {c.name, c.cards.map(&.raw)} } ==
               order.map { |c| {c.name, c.cards.map(&.raw)} }
        raise Error.new("that lane order would not read back from the text")
      end
      shift
    end

    # A new lane named *name* with *card* in it, from the "+" target
    # (frame headings-new-column, as approved, with the heading marked
    # `{swimlane}`): a heading at the last lane's level, written after
    # the last lane's last line, and the card's lines moved under it. The
    # one line a drop writes, rather than moves.
    def self.new_lane(body : String, board : Board, card : Card, name : String) : NewLane
      headings!(board)
      name = name.strip
      raise Error.new("a lane needs a name") if name.empty? || name.includes?('\n') || name.includes?('\r')
      if same = board.columns.find { |c| key(c.name) == key(name) }
        raise Error.new("there is already a lane named #{same.name.inspect}: drop the card on it")
      end
      last = board.columns.last? || raise Error.new("this board has no lane to put a new one after")
      lines = body.split('\n')
      unless lines[card.line]? == card.raw
        raise Stale.new("line #{card.line} has changed since the board was read")
      end
      unless board.columns.any? { |c| c.cards.any? { |k| k.line == card.line } }
        raise Error.new("this card is on no lane of this board")
      end
      # A CRLF note gets a CRLF heading, as `.move` keeps a card's ending.
      ending = last.raw.try(&.ends_with?('\r')) ? "\r" : ""
      heading = "#{"#" * last.level.not_nil!} #{name} {swimlane}#{ending}"
      made = NewLane.new(block_shift(card.line, card.last, last.last.not_nil! + 1), heading)
      made_text = apply(lines, made).join('\n')
      prose_kept!(body, made_text, made.shift, 1)
      after = read(made_text).find { |b| b.line == board.line }
      expected = board.columns.map { |c| {c.name, c.cards.reject { |k| k.line == card.line }.map(&.raw)} }
      expected << {name, [card.raw]}
      unless after && after.columns.map { |c| {c.name, c.cards.map(&.raw)} } == expected
        raise Error.new("a lane named #{name.inspect} would not read back from the heading it writes")
      end
      made
    end

    # The lane of *board* whose name matches *name* as a column name is
    # matched, for a caller that has only a name (`burl_board_move`).
    # Refused when no lane has it, or when more than one does.
    def self.lane_named(board : Board, name : String) : Column
      found = board.columns.select { |c| key(c.name) == key(name) }
      raise Error.new("this board has no lane named #{name.strip.inspect}") if found.empty?
      if found.size > 1
        raise Error.new("#{found.size} lanes on this board are named #{found.first.name.inspect}")
      end
      found.first
    end

    # A setext heading's underline.
    UNDERLINE = /\A {0,3}(?:=+|-+)[ \t]*\r?\z/

    # Refuses a move after which a line it did not move reads differently:
    # every line outside the moved block, blank ones aside, must keep its
    # text and the kind of block it is in, so prose left behind can never
    # become a heading, or a paragraph a card's continuation (burl-support's
    # H2); and two such lines that were in one block must stay in one, and
    # two in different blocks stay apart, so two quotes or two lists never
    # join into one (LB1; burl-coordinator, 2026-11-01). The moved block is
    # *shift*'s lines, with *added* new lines written just above it (a new
    # lane's heading). A line that was an underlined heading's words gets
    # its own refusal, saying how to make room (L1); anything else is
    # Paul's sentence for it (2026-11-01, by question prompt relayed by
    # burl-coordinator: "New sentence").
    private def self.prose_kept!(before : String, after : String, shift : Shift, added : Int32) : Nil
      was = before.split('\n')
      now = after.split('\n')
      was_kinds = kinds(before)
      now_kinds = kinds(after)
      gone = shift.from...(shift.from + shift.count)
      came = shift.to...(shift.to + shift.count + added)
      left = (0...was.size).reject { |i| gone.includes?(i) || was[i].strip.empty? }
      right = (0...now.size).reject { |i| came.includes?(i) || now[i].strip.empty? }
      left.each_with_index do |i, k|
        j = right[k]?
        if j && was[i] == now[j] && was_kinds[i].try(&.[0]) == now_kinds[j].try(&.[0])
          next if k.zero?
          joined = was_kinds[left[k - 1]].try(&.[1]) == was_kinds[i].try(&.[1])
          together = now_kinds[right[k - 1]].try(&.[1]) == now_kinds[j].try(&.[1])
          next if joined == together
          # A split is let stand when only the moved lines (and blanks) come
          # between the two, as a card with another list marker dropped
          # into a list does (burl-support's LB3; burl-coordinator,
          # 2026-11-01). A join is always refused.
          next if joined && (right[k - 1] + 1...j).all? { |n| came.includes?(n) || now[n].strip.empty? }
          raise Error.new(PROSE_CHANGED)
        end
        if was_kinds[i].try(&.[0].starts_with?("heading")) && UNDERLINE.matches?(was[i + 1]? || "")
          raise Error.new("#{was[i].strip.inspect} is a heading underlined with --- or ===, so a line put " \
                          "right above it would join its words: put a blank line above it and try again")
        end
        raise Error.new(PROSE_CHANGED)
      end
    end

    PROSE_CHANGED = "moving it would change how the text around it reads, so nothing was moved"

    # The kind of top-level block each line of *body* is in, as cmark
    # reads it, and which block: its type with a heading's level, and the
    # block's place among the top-level blocks. Nil on a line no block
    # covers.
    private def self.kinds(body : String) : Array({String, Int32}?)
      lines = body.split('\n')
      line_of = Doc.line_map(body)
      out = Array({String, Int32}?).new(lines.size, nil)
      Doc.with_tree(body) do |root|
        index = 0
        Doc.children(root) do |node|
          kind = Doc.type(node).to_s.downcase
          kind += heading_level(node).to_s if Doc.type(node).heading?
          (Doc.line(node)..(Doc::Lib.cmark_node_get_end_line(node).to_i - 1)).each do |n|
            at = line_of[n]?
            out[at] = {kind, index} if at && at < out.size
          end
          index += 1
        end
      end
      out
    end

    # *lines* with *made*'s card moved and its heading written above it.
    def self.apply(lines : Array(String), made : NewLane) : Array(String)
      out = shift(lines, made.shift)
      out.insert(made.shift.to, made.heading)
      out
    end

    # The shift that moves lines *first*..*last* so they start at line
    # *dest* of the body as it stands. Refused when *dest* is inside them.
    private def self.block_shift(first : Int32, last : Int32, dest : Int32) : Shift
      # Unreachable from the three moves above, and so untested: each
      # puts its block at another card, at another lane's heading or at a
      # lane's end, none of them inside the block. Removing the raise
      # survives every spec (lane-boardheadings' mutant M20). A guard, as
      # `.reorder`'s is, not a tested arm.
      if first < dest <= last
        raise Error.new("lines cannot be put inside themselves")
      end
      count = last - first + 1
      Shift.new(first, count, dest > first ? dest - count : dest)
    end

    private def self.headings!(board : Board) : Nil
      return if board.headings?
      raise Error.new("this board's cards move by their col: pair; its columns are not {swimlane} headings")
    end

    # The col: form's moves write `col:` pairs and the heading's list,
    # which mean nothing on a headings board (the forms do not mix).
    private def self.list!(board : Board) : Nil
      return unless board.headings?
      raise Error.new("this board's columns are its {swimlane} headings: a card moves by its lines, " \
                      "and no col: pair is written")
    end
  end

  # The lane of *board* named *name*, refused when none or several are.
  def self.lane_named(board : Board, name : String) : Column
    Boards.lane_named(board, name)
  end

  # The block move that puts *card* into *lane* of a
  # headings board, above *before* there or last when *before* is nil;
  # nil when nothing would change.
  def self.move_to_lane(body : String, board : Board, card : Card, lane : Column, before : Card?) : Shift?
    Boards.move_to_lane(body, board, card, lane, before)
  end

  # The block move that puts *lane* of a headings board above *before*,
  # or last when *before* is nil; nil when nothing would change.
  def self.move_lane(body : String, board : Board, lane : Column, before : Column?) : Shift?
    Boards.move_lane(body, board, lane, before)
  end

  # A new lane named *name* on a headings board, with *card* moved into it.
  def self.new_lane(body : String, board : Board, card : Card, name : String) : NewLane
    Boards.new_lane(body, board, card, name)
  end

  # *body* with *made*'s card moved and its heading written above it.
  def self.apply(body : String, made : NewLane) : String
    Boards.apply(body.split('\n'), made).join('\n')
  end
end
