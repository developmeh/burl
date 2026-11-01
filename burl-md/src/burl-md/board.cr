require "./doc"
require "./question"
require "./reader"

module BurlMd
  # One card: a checkbox item on a board (plan 1009, BOARD-MODEL).
  struct Card
    # 0-based line in the body, the line its checkbox is on.
    getter line : Int32
    # That line, whole, as the body had it. A move's edit carries it as
    # its `before`.
    getter raw : String
    # The text after the checkbox, less burl's todo.txt stamp and the
    # card's `col:` pair.
    getter text : String
    getter? checked : Bool
    # The name of the column the card is in, or nil when the board has
    # no column to put it in (a bare `{board}` whose cards name none).
    getter column : String?
    # Whether a `col:` pair put the card in its column. A card with no
    # pair sits in the board's first column without one.
    getter? placed : Bool
    # The checkboxes nested under the card, and how many are ticked.
    getter subtasks : Int32
    getter subtasks_done : Int32
    # The character range of the `col:<name>` that placed the card, in
    # `raw`, which a move rewrites; nil when no pair placed it.
    getter pair : {Int32, Int32}?
    # The 0-based line the card's item ends on: its own line, or the last
    # line of its subtasks and anything else nested under it, less the
    # blank lines after. A reorder moves `line..last` as one block.
    getter last : Int32

    def initialize(@line : Int32, @raw : String, @text : String, @checked : Bool, @column : String?,
                   @placed : Bool, @subtasks : Int32, @subtasks_done : Int32, @pair : {Int32, Int32}? = nil,
                   last : Int32? = nil)
      @last = last || @line
    end
  end

  # One column, by its name as written, with its cards in line order.
  record Column, name : String, cards : Array(Card)

  # Lines moved as one block, keeping each line's identity: *count*
  # lines starting at *from*, put back so the first of them is line *to*
  # of the result. What a card's reorder within its column makes (frame
  # BD1); `BurlMd.shift` applies it to a body.
  record Shift, from : Int32, count : Int32, to : Int32

  # A card moved to another column at a place in it: its pair's edit, and
  # the block move that puts it there, nil when its line already does
  # (`BurlMd.place`).
  record Placement, edits : Array(Edit), shift : Shift?

  # A board: the section under a heading marked `{board}` or
  # `{board: Todo, Doing, Done}` (Paul, 2026-10-31, review 1010 item 2),
  # with each card in the column its `col:` pair names (item 1).
  struct Board
    # 0-based line of the marked heading.
    getter line : Int32
    # That line, whole, as the body had it. A column reorder's edit
    # carries it as its `before`.
    getter raw : String
    getter level : Int32
    # The heading's text, less the marker.
    getter title : String
    # The columns the marker names, in its order, then any column a card
    # names that the marker does not, in the order cards first name it,
    # so no card disappears from the board.
    getter columns : Array(Column)
    # Cards with no column to sit in: only on a bare `{board}` whose
    # cards name none.
    getter unplaced : Array(Card)

    def initialize(@line : Int32, @raw : String, @level : Int32, @title : String, @columns : Array(Column),
                   @unplaced : Array(Card))
    end
  end

  module Boards
    # The marker at the end of a heading's text, with an optional column
    # list. Lowercase exactly, as `{single}` is.
    MARKER = /(?:\A|\s)(\{board(?::([^{}]*))?\})\z/

    # A card's column: the todo.txt pair `col:<name>`, at the start of a
    # run of plain text or after whitespace in it. Only plain text counts
    # (burl-support's B2, 2026-10-31): a `col:` inside a code span, a
    # link or a wiki link is the card's words, and a move must not
    # rewrite it. The first pair on the card's first line places the
    # card; a pair on a continuation line is words too.
    PAIR = /(\A|\s)(col:(\S+))/

    # A wiki link, which cmark reads as plain text but burl reads as a
    # link to a note.
    WIKI = /\[\[[^\]]*\]\]/

    def self.read(body : String) : Array(Board)
      lines = body.split('\n')
      line_of = Doc.line_map(body)
      boards = [] of Board
      Doc.with_tree(body) do |root|
        # Top-level blocks only, as tables: a heading inside a block quote
        # or a list item carries the container's marker on its raw line.
        blocks = [] of Doc::NodeP
        Doc.children(root) { |c| blocks << c }
        blocks.each_with_index do |node, i|
          next unless Doc.type(node).heading?
          title, declared = marker(node, lines, line_of) || next
          level = Doc::Lib.cmark_node_get_heading_level(node).to_i
          cards = [] of Card
          blocks[(i + 1)..].each do |block|
            if Doc.type(block).heading?
              break if Doc::Lib.cmark_node_get_heading_level(block).to_i <= level
              break if marker(block, lines, line_of)
            end
            next unless Doc.type(block).list?
            Doc.children(block) do |item|
              next unless Doc.tasklist_item?(item)
              card = card(item, lines, line_of)
              cards << card if card
            end
          end
          line = line_of[Doc.line(node)]? || next
          boards << arrange(line, lines[line], level, title, declared, cards)
        end
      end
      boards
    end

    # The edit that moves *card* to the column named *column*: the pair
    # that placed it rewritten, or one added at the end of its first
    # line. Empty when the card is already there. A name the board has
    # no column for is not refused: a column exists because a card names
    # it, so moving a card there is how a column is made (burl-support's
    # B1, 2026-10-31). An existing column is matched as a pair is, and
    # written in its own spelling. A name the pair would not carry is
    # refused (below).
    def self.move(body : String, board : Board, card : Card, column : String) : Array(Edit)
      raise Error.new("a column needs a name") if column.strip.empty?
      name = board.columns.find { |c| key(c.name) == key(column) }.try(&.name) || column.strip
      return [] of Edit if card.placed? && card.column == name
      lines = body.split('\n')
      unless lines[card.line]? == card.raw
        raise Stale.new("line #{card.line} has changed since the board was read")
      end
      pair = "col:#{name.gsub(/\s+/, "-")}"
      after =
        if at = card.pair
          card.raw[0, at[0]] + pair + card.raw[at[1]..]
        else
          ending = card.raw.ends_with?('\r') ? "\r" : ""
          card.raw.rchop('\r').rstrip + " #{pair}" + ending
        end
      # The edit is kept only if the board, read again with it applied,
      # has the card placed in that column (burl-support's M1 and M2,
      # 2026-10-31). A pair counts only as plain text, so a name markdown
      # reads as markup, a URL GFM links, or a pair appended inside a
      # code span the next line closes is written and then read as the
      # card's words, leaving it unplaced.
      lines[card.line] = after
      landed = read(lines.join('\n')).find { |b| b.line == board.line }
        .try(&.columns.flat_map(&.cards).find { |c| c.line == card.line })
      unless landed && landed.placed? && landed.column.try { |c| key(c) } == key(name)
        raise Error.new("a column named #{column.strip.inspect} cannot be written as a col: pair " \
                        "on this card: written, it would not read back as one")
      end
      [Edit.new(card.line, card.raw, after)]
    end

    # *card* moved to the column named *column*, just above *before* there
    # or last in it when *before* is nil (Paul, review 1098 item 1: a card
    # dropped in another column lands "under the pointer; the pair is
    # written and the card's lines move there"). `.move`'s pair edit, then
    # `.reorder`'s block move on the text with that edit in it, so both are
    # read back as those two are. Rows in the edits are numbered as *body*
    # stands; the shift as it stands after them, which is the same lines,
    # since a pair edit rewrites a line and adds none. *before* from any
    # other column is refused.
    def self.place(body : String, board : Board, card : Card, column : String, before : Card?) : Placement
      edits = move(body, board, card, column)
      lines = body.split('\n')
      edits.each { |e| lines[e.line] = e.after }
      moved = lines.join('\n')
      again = read(moved).find { |b| b.line == board.line } || raise Stale.new("the board is not where it was read")
      target = again.columns.find { |c| c.cards.any? { |k| k.line == card.line } } ||
               raise Error.new("the card did not land in #{column.strip.inspect}")
      held = target.cards.find! { |k| k.line == card.line }
      above = nil
      if before
        above = target.cards.find { |k| k.line == before.line } ||
                raise Error.new("a card is placed above a card of the column it goes to")
      end
      Placement.new(edits, reorder(moved, again, held, above))
    end

    # The block move that puts *card* just above *before* in its own
    # column, or last in it when *before* is nil (frame BD1, Paul,
    # 2026-11-01: "the card and its subtasks move, its col: pair
    # untouched"). The card's lines, `line..last`, move together and no
    # line is rewritten, so each keeps its identity. Nil when the column
    # already has that order. A card that sits in no column, or a
    # *before* from another column, is refused: this never changes a
    # card's column, which is `.move`'s work.
    def self.reorder(body : String, board : Board, card : Card, before : Card?) : Shift?
      column = board.columns.find { |c| c.cards.any? { |k| k.line == card.line } }
      raise Error.new("this card is in no column to reorder within") unless column
      if before && column.cards.none? { |k| k.line == before.line }
        raise Error.new("a card is reordered only within its own column")
      end
      return nil if before && before.line == card.line
      lines = body.split('\n')
      [card, before].each do |c|
        next unless c
        unless lines[c.line]? == c.raw
          raise Stale.new("line #{c.line} has changed since the board was read")
        end
      end
      order = column.cards.reject { |k| k.line == card.line }
      at = before ? order.index! { |k| k.line == before.line } : order.size
      wanted = order.map(&.raw).insert(at, card.raw)
      return nil if wanted == column.cards.map(&.raw)
      target = before ? before.line : column.cards.last.last + 1
      # Unreachable after the checks above, and so untested: *before* is
      # another card of this column, never a line inside *card*, and the
      # column's last card ends at or after *card*. Removing the raise
      # survives every spec (lane-boardview2's mutant M9). A guard, not a
      # tested arm.
      if card.line < target <= card.last
        raise Error.new("a card cannot be put inside its own subtasks")
      end
      count = card.last - card.line + 1
      shift = Shift.new(card.line, count, target > card.line ? target - count : target)
      # Kept only if the board, read again, has the column in that order
      # with the card's subtasks still under it: a block moved into
      # another list's lazy continuation, say, would read otherwise.
      landed = read(Boards.shift(lines, shift).join('\n')).find { |b| b.line == board.line }
        .try(&.columns.find { |c| c.name == column.name })
      unless landed && landed.cards.map(&.raw) == wanted &&
             landed.cards.find { |k| k.raw == card.raw }.try(&.subtasks) == card.subtasks
        raise Error.new("that order would not read back: moved there, the card would not stay where it was put")
      end
      shift
    end

    # The edit that rewrites the board's heading to list its columns in
    # *names*' order (frame BD2, Paul, 2026-11-01: "a drop rewrites only
    # the heading's list of columns"). *names* is every column the board
    # has, each once, matched as a pair is. A column only cards name is
    # written into the list too, so the order sticks. Empty when the
    # heading already lists exactly that.
    def self.order_columns(body : String, board : Board, names : Array(String)) : Array(Edit)
      have = board.columns.map(&.name)
      unless names.size == have.size && names.map { |n| key(n) }.sort! == have.map { |n| key(n) }.sort!
        raise Error.new("a column order names each of the board's columns once")
      end
      lines = body.split('\n')
      unless lines[board.line]? == board.raw
        raise Stale.new("line #{board.line} has changed since the board was read")
      end
      spelled = names.map { |n| have.find! { |h| key(h) == key(n) } }
      raw = board.raw
      ending = raw.ends_with?('\r') ? "\r" : ""
      text = raw.rchop('\r')
      close = text.rstrip.match(Reader::ATX_CLOSE).try(&.[0]) || ""
      head = text.rstrip.rchop(close).rstrip
      m = /\{board(?::[^{}]*)?\}\z/.match(head) || raise Error.new("this heading's marker cannot be rewritten")
      marker = "{board: #{spelled.join(", ")}}"
      return [] of Edit if m[0] == marker
      after = head[0, m.begin(0)] + marker + text[head.size..] + ending
      lines[board.line] = after
      landed = read(lines.join('\n')).find { |b| b.line == board.line }
      unless landed && landed.columns.map(&.name) == spelled
        raise Error.new("that order would not read back from the heading: a column's name holds a comma or a brace")
      end
      [Edit.new(board.line, raw, after)]
    end

    # *lines* with *shift* applied.
    def self.shift(lines : Array(String), shift : Shift) : Array(String)
      out = lines.dup
      block = out[shift.from, shift.count]
      out[shift.from, shift.count] = [] of String
      out[shift.to, 0] = block
      out
    end

    # How a column name and a pair's value are compared: case ignored,
    # and a run of whitespace in a name read as the hyphen a pair writes
    # in its place, because a todo.txt pair cannot hold a space.
    private def self.key(name : String) : String
      name.strip.gsub(/\s+/, "-").downcase
    end

    # The heading's title and its declared columns, or nil when it is
    # not marked. cmark's text decides the marker ends the heading; the
    # raw line decides it is really there, written and not escaped. That
    # second test also refuses a marker in a code span, whose raw line
    # ends in a backtick, so unlike `Reader.marker` this needs no check
    # of the heading's last node (a mutant without it changed nothing).
    private def self.marker(heading : Doc::NodeP, lines : Array(String), line_of : Array(Int32)) : {String, Array(String)}?
      text = text_of(heading)
      m = MARKER.match(text) || return nil
      breaks = 0
      Doc.children(heading) { |c| breaks += 1 if Doc.type(c).softbreak? || Doc.type(c).linebreak? }
      burl = line_of[Doc.line(heading) + breaks]? || return nil
      raw = (lines[burl]? || return nil).rstrip.sub(Reader::ATX_CLOSE, "").rstrip
      return nil if raw.ends_with?("\\#{m[1]}") || !raw.ends_with?(m[1])
      declared = (m[2]? || "").split(',').map(&.strip).reject(&.empty?)
      {text[0, m.begin(0)].rstrip, declared}
    end

    # The card on *item*'s line, or nil when that line is not a whole
    # burl line (a lone carriage return shares it with another of cmark's
    # lines, and a move would write into text that is not the card).
    private def self.card(item : Doc::NodeP, lines : Array(String), line_of : Array(Int32)) : Card?
      n = Doc.line(item)
      return nil unless Doc.own_line?(line_of, n)
      line = line_of[n]
      raw = lines[line]? || return nil
      cell = Reader::CHECKBOX.match(raw) || return nil
      at = pair_in(item, n, raw)
      value = at.try { |(from, to)| raw[from + 4...to] }
      # The pair is cut with the gap it leaves joined to one space, and
      # nothing else in the card's words is respaced.
      words = at ? raw[0, at[0]].rstrip + " " + raw[at[1]..].lstrip : raw
      text = words[cell[0].size..].strip.sub(Reader::STAMP, "").strip
      total, done = subtasks(item)
      Card.new(line, raw, text, Doc.checked?(item), value, !at.nil?, total, done, at,
        last_line(item, lines, line_of, line))
    end

    # The last burl line of *item*, less the blank lines cmark may count
    # into its end, and never before *line*, its first.
    private def self.last_line(item : Doc::NodeP, lines : Array(String), line_of : Array(Int32), line : Int32) : Int32
      last = line_of[Doc::Lib.cmark_node_get_end_line(item).to_i - 1]? || line
      last = {last, lines.size - 1}.min
      while last > line && lines[last].strip.empty?
        last -= 1
      end
      {last, line}.max
    end

    # Where the pair that places the card sits in *raw*: the character
    # range of `col:<name>`, or nil. Looked for only in cmark's plain
    # text nodes on the card's first line (cmark line *n*), outside any
    # wiki link, and the first one found wins. A text node's place is
    # cmark's source position (1-based byte columns, end inclusive),
    # turned into character offsets of the raw line.
    private def self.pair_in(item : Doc::NodeP, n : Int32, raw : String) : {Int32, Int32}?
      wikis = raw.scan(WIKI).map { |m| {m.begin(0), m.end(0)} }
      found = nil
      each_text(item) do |node|
        next if found
        next unless Doc.line(node) == n && Doc::Lib.cmark_node_get_end_line(node).to_i - 1 == n
        from = raw.byte_index_to_char_index(Doc::Lib.cmark_node_get_start_column(node).to_i - 1) || next
        to = raw.byte_index_to_char_index(Doc::Lib.cmark_node_get_end_column(node).to_i) || raw.size
        segment = raw[from...to]
        offset = 0
        while m = PAIR.match(segment, offset)
          start = from + m.begin(2)
          stop = from + m.end(2)
          if wikis.none? { |(a, b)| start < b && stop > a }
            found = {start, stop}
            break
          end
          offset = m.end(0)
        end
      end
      found
    end

    # The plain text nodes under a card, in order. Code spans, links,
    # images and raw HTML are passed over whole; emphasis is read
    # through. A nested list's text is reached too, and left out by
    # `pair_in`'s first-line test, since it is on a later line.
    private def self.each_text(p : Doc::NodeP, &block : Doc::NodeP ->) : Nil
      Doc.children(p) do |c|
        case Doc.type(c)
        when .text?
          block.call(c)
        when .code?, .link?, .image?, .html_inline?
          next
        else
          each_text(c, &block)
        end
      end
    end

    # Every checkbox nested under *item*, at any depth, and how many of
    # them are ticked.
    private def self.subtasks(item : Doc::NodeP) : {Int32, Int32}
      total = 0
      done = 0
      Doc.children(item) do |child|
        Doc.children(child) do |nested|
          next unless Doc.tasklist_item?(nested)
          total += 1
          done += 1 if Doc.checked?(nested)
          t, d = subtasks(nested)
          total += t
          done += d
        end
      end
      {total, done}
    end

    # The board: declared columns first, then each column a card names
    # that is not declared, then every card in its column. A card read
    # here carries its pair's value as written in `column`; the board
    # gives it the column's own name.
    private def self.arrange(line : Int32, raw : String, level : Int32, title : String, declared : Array(String),
                             cards : Array(Card)) : Board
      # Two declared names that match as one (`Re-test` and `Re test`)
      # are one column, under the first spelling; a second could never
      # hold a card (burl-support's L2).
      names = declared.uniq { |n| key(n) }
      cards.each do |card|
        value = card.column || next
        names << value unless names.any? { |n| key(n) == key(value) }
      end
      buckets = names.map { |n| {n, [] of Card} }
      unplaced = [] of Card
      cards.each do |card|
        name = if value = card.column
                 names.find { |n| key(n) == key(value) }
               else
                 names.first?
               end
        placed = Card.new(card.line, card.raw, card.text, card.checked?, name, card.placed?,
          card.subtasks, card.subtasks_done, card.pair, card.last)
        if name
          buckets.find! { |(n, _)| n == name }[1] << placed
        else
          unplaced << placed
        end
      end
      Board.new(line, raw, level, title, buckets.map { |(n, c)| Column.new(n, c) }, unplaced)
    end

    # A heading's text, markup stripped, as `Reader.text_of` reads it.
    private def self.text_of(p : Doc::NodeP) : String
      String.build { |io| append_text(io, p) }
    end

    private def self.append_text(io : IO, p : Doc::NodeP) : Nil
      t = Doc.type(p)
      if t.softbreak? || t.linebreak?
        io << ' '
      elsif lit = Doc.literal(p)
        io << lit
      end
      Doc.children(p) { |c| append_text(io, c) }
    end
  end

  # Every board in *body*, in document order.
  def self.boards(body : String) : Array(Board)
    Boards.read(body)
  end

  # The edit that moves *card* on *board* to the column named *column*.
  def self.move(body : String, board : Board, card : Card, column : String) : Array(Edit)
    Boards.move(body, board, card, column)
  end

  # *card* moved to the column named *column*, above *before* there or
  # last when *before* is nil: the pair's edit and the block move.
  def self.place(body : String, board : Board, card : Card, column : String, before : Card?) : Placement
    Boards.place(body, board, card, column, before)
  end

  # The block move that puts *card* above *before* in its own column, or
  # last there when *before* is nil; nil when nothing would change.
  def self.reorder(body : String, board : Board, card : Card, before : Card?) : Shift?
    Boards.reorder(body, board, card, before)
  end

  # The edit that lists *board*'s columns in the heading in *names*' order.
  def self.order_columns(body : String, board : Board, names : Array(String)) : Array(Edit)
    Boards.order_columns(body, board, names)
  end

  # *body* with *shift*'s lines moved. Raises `Stale` when the body is too
  # short to hold them.
  def self.shift(body : String, shift : Shift) : String
    lines = body.split('\n')
    unless shift.count > 0 && 0 <= shift.from && shift.from + shift.count <= lines.size &&
           0 <= shift.to && shift.to + shift.count <= lines.size
      raise Stale.new("lines #{shift.from}..#{shift.from + shift.count - 1} are not in this body")
    end
    Boards.shift(lines, shift).join('\n')
  end
end
