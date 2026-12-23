module BurlMd
  # The write-back half of #213: one `|`-delimited field of one line of
  # markdown source, found and replaced by *position in that line*.
  #
  # ## Why this exists at all
  #
  # cmark is the parser and it is one-way. `Markdown.table_row?` /
  # `table_cell?` / `table_columns` read a parsed tree, and until #213
  # burl's `Markdown::Node` carried no source position of any kind --
  # the module comment there says so out loud ("burl's `Node` carries
  # no source positions, so there is nothing to re-scan the body
  # with"). #213 gives `TableRow` alone a `start_line`, which answers
  # *which line* a cell is on; nothing in cmark answers *which
  # characters of it*, because the delimiter row and the pipes are
  # consumed by the parser and never appear in the tree.
  #
  # So this module re-splits the raw line, and the one thing it must
  # get right is agreeing with cmark about where the cells are. It is
  # deliberately raylib-free and cmark-free, and every rule below was
  # checked against the real parser first (see the probe transcript in
  # #213's discussion) rather than read off the spec and hoped for.
  # `burl-md/spec/tables_spec.cr` now also checks it against the parser
  # on every row of its fixtures.
  #
  # ## Why it lives in burl-md
  #
  # It was `Burl::UI::TableSource` until plan 1009's TABLE-MODEL moved
  # the table grammar here, so that an agent's table tools and the
  # reading view's cell editor split a row the same way. It requires
  # nothing, so burl-ui reaches it with `require "burl-md/table_source"`
  # without pulling in the rest of the shard.
  #
  # ## The splitting rule, exactly
  #
  # GFM splits a table row into cells *before* any inline parsing, on
  # pipes, with only one escape:
  #
  #   * A leading `|` and a trailing `|` are optional delimiters, not
  #     empty cells. `a | b` and `| a | b |` are the same two cells.
  #   * A pipe preceded by an **odd** number of backslashes is escaped
  #     and stays inside the cell. `\|` is one cell character; `\\|`
  #     is a literal backslash *and* a delimiter.
  #   * **A pipe inside a code span still splits.** This is the rule
  #     that surprises people, and it is real: `` | `a|b` | `` parses
  #     as two cells reading `` `a `` and `` b` ``. Verified against
  #     cmark-gfm, not assumed -- which is also why this module can be
  #     a plain character scan with no inline knowledge at all.
  #   * Leading and trailing whitespace around a cell is stripped by
  #     the parser, so it is presentation and this module is free with
  #     it (see `.replace`).
  #
  # ## What it deliberately does not do
  #
  # **Nothing here adds or removes a cell.** `.replace` returns nil
  # for a column the source row does not have, and #213's caller
  # refuses to focus such a cell in the first place. That is the
  # ragged-row rule stated as code: GFM pads a short body row with
  # empty cells *for rendering* (cmark really does hand back
  # `table_columns` cells for `| 1 |` under a three-column header), and
  # writing into one of those phantom cells would mean appending
  # pipes to the line -- a structural edit, which #213 puts out of
  # scope and #214 covers the formatting half of.
  module TableSource
    # The character ranges of `line`'s cells, in order: `{start, stop}`
    # pairs with `stop` exclusive, covering the text *between*
    # delimiters including whatever whitespace pads it.
    #
    # Ranges rather than the strings themselves because the caller is
    # a rewriter: it has to splice back into the original line, and a
    # list of substrings has thrown away where they came from.
    #
    # An empty array for a line with no pipe at all -- not a
    # one-cell answer. A line that is not a table row has no cells,
    # and `.replace` returning nil for it is the honest outcome; a
    # `{0, line.size}` here would make "the whole of some unrelated
    # paragraph" look like column zero of something.
    def self.cells(line : String) : Array({Int32, Int32})
      result = [] of {Int32, Int32}
      return result unless line.includes?('|')

      # The optional leading and trailing delimiters. Measured off the
      # *trimmed* line but reported in the original line's coordinates,
      # because everything downstream splices into the original.
      # An array: a column of a `String` that holds more than ASCII is
      # found by walking it from the start.
      chars = line.chars
      from = 0
      while from < chars.size && chars[from].whitespace?
        from += 1
      end
      to = chars.size
      while to > from && chars[to - 1].whitespace?
        to -= 1
      end
      return result if from >= to

      from += 1 if chars[from] == '|'
      # `escaped?` and not a bare `line[to - 2] != '\\'`: `a\\|` ends
      # with a literal backslash followed by a real delimiter, and the
      # naive test reads it as an escaped pipe and loses the last cell.
      to -= 1 if to > from && chars[to - 1] == '|' && !escaped?(chars, to - 1)
      return result if from > to

      start = from
      i = from
      while i < to
        if chars[i] == '|' && !escaped?(chars, i)
          result << {start, i}
          start = i + 1
        end
        i += 1
      end
      result << {start, to}
      result
    end

    # Each of `.cells` as written, *ranges* being what `.cells` answered.
    # Taken off an array once: slicing the line by column for each cell
    # walks it from the start every time.
    def self.texts(line : String, ranges : Array({Int32, Int32}) = cells(line)) : Array(String)
      chars = line.chars
      ranges.map { |(from, to)| chars[from...to].join }
    end

    # How many cells `line` has as *source*. The number a caller may
    # address, which is not the number the renderer draws: see the
    # module comment on ragged rows.
    def self.cell_count(line : String) : Int32
      cells(line).size
    end

    # Column `index`'s source text, whitespace-stripped -- the
    # characters an author typed, `**bold**` and `\|` and
    # `[[wikilink]]` included, rather than what they render as. That
    # distinction is the whole of #213's "the caret edits the source"
    # decision; see burl-ui's `App#focus_table_cell!`.
    def self.cell(line : String, index : Int32) : String?
      return nil if index < 0
      range = cells(line)[index]?
      return nil unless range
      line[range[0]...range[1]].strip
    end

    # `line` with column `index` replaced by `text`, or nil when the
    # row has no such column.
    #
    # `text` is written **verbatim**: it is source, so a caller that
    # took it from a person must have run it through `.escape` first.
    # Not folded in here because the two are separate jobs -- a
    # rewriter that also escaped could not be used to write a
    # deliberately-escaped string back, and a spec of the splitter
    # could not tell the two failures apart.
    #
    # ## The one space either side
    #
    # The replaced field is spelled `" #{text} "` rather than padded
    # to whatever width the author had. That is a deliberate loss and
    # it is #214's ticket, not this one's: preserving a hand-aligned
    # table's column padding is a whole separate problem (it has to
    # re-align *every* row when one cell grows, or the alignment it
    # preserved is worse than none). One space either side is GFM's
    # conventional spelling and what every generator emits.
    #
    # It also closes a real escaping hole for free. A cell whose text
    # ends in a backslash -- `a\` -- written with no trailing space
    # would put that backslash directly against the closing `|` and
    # escape the delimiter, merging two cells. With the space there,
    # the backslash can only ever escape a space, which is nothing.
    def self.replace(line : String, index : Int32, text : String) : String?
      # Guarded, because Crystal's `Array#[]?` counts a negative index
      # from the *end* -- so a stale ordinal would not miss, it would
      # rewrite the last cell of the row.
      return nil if index < 0
      range = cells(line)[index]?
      return nil unless range
      "#{line[0...range[0]]} #{text} #{line[range[1]..]}"
    end

    # `line` with its cells in a new order: cell `j` of the answer is
    # cell `order[j]` of `line`, each moved with the spacing around it,
    # so the pipes and anything outside them stay where they were (plan
    # 1009, TABLE-REMAP). Nil when `order` does not name every cell of
    # the line exactly once.
    #
    # Also nil for a last cell, with no closing pipe after it, that ends
    # in an odd run of backslashes: moved anywhere but last, the pipe
    # that follows it would be read as escaped and two cells would merge.
    def self.reorder(line : String, order : Array(Int32)) : String?
      layout(line, order.map(&.as(Int32 | String)))
    end

    # `line` laid out as other columns: cell `j` of the answer is cell
    # `picks[j]` of `line`, moved with its spacing, when that is an index,
    # and a new cell reading that text, spelled ` text ` as `.replace`
    # spells one, when it is a string (plan 1009, TABLE-REMAP-GUARD: a
    # column the other copy added). Nil when the indices do not name
    # every cell of the line exactly once, so no cell is ever dropped.
    #
    # Also nil for a line with no closing pipe that gains a cell, since
    # the new last cell would need one, and for a last cell with no
    # closing pipe that ends in an odd run of backslashes: moved anywhere
    # but last, the pipe that follows it would be read as escaped and two
    # cells would merge.
    def self.layout(line : String, picks : Array(Int32 | String)) : String?
      ranges = cells(line)
      return nil if ranges.empty?
      return nil unless picks.compact_map(&.as?(Int32)).sort! == (0...ranges.size).to_a
      last = ranges.last[1]
      fields = texts(line, ranges)
      if line[last]? != '|'
        return nil if picks.size != fields.size
        return nil if picks.last != fields.size - 1 && escaped?((fields.last + "|").chars, fields.last.size)
      end
      pieces = picks.map { |pick| pick.is_a?(Int32) ? fields[pick] : " #{pick} " }
      "#{line[0...ranges.first[0]]}#{pieces.join('|')}#{line[last..]}"
    end

    # `line` with a new cell reading *text* at column *index*, the cells
    # from *index* on moved one place right (plan 1009, TABLE-COLUMNS).
    # Spelled ` text ` as `.layout` spells one. Nil for a line with no
    # closing pipe, whose new last cell would need one, and for an *index*
    # past the line's last cell.
    def self.insert_cell(line : String, index : Int32, text : String) : String?
      ranges = cells(line)
      return nil if ranges.empty? || index < 0 || index > ranges.size
      layout(line, (0...ranges.size).map(&.as(Int32 | String)).insert(index, text))
    end

    # `line` without its cell *index*, every other cell kept with its
    # spacing (plan 1009, TABLE-COLUMNS). Nil when the row has no such
    # cell, when it is the line's only cell (a table with no column is no
    # table), or when what is left would have no pipe at all and so read
    # as a paragraph.
    def self.remove_cell(line : String, index : Int32) : String?
      return nil if index < 0
      ranges = cells(line)
      return nil if ranges.size < 2 || index >= ranges.size
      last = ranges.last[1]
      fields = texts(line, ranges)
      fields.delete_at(index)
      rest = "#{line[0...ranges.first[0]]}#{fields.join('|')}#{line[last..]}"
      cells(rest).empty? ? nil : rest
    end

    # `text` made safe to sit inside a table cell.
    #
    # Two things can break the row and both are silent:
    #
    #   * **A bare `|`** ends the cell early and shifts every column
    #     after it. Escaped to `\|`, which is what an author would
    #     have typed; a pipe that is *already* escaped is left alone,
    #     so this is idempotent and a round trip through the cell
    #     editor changes nothing.
    #   * **A newline** ends the row, and would turn one table row
    #     into two lines of something that is no longer a table.
    #     Folded to a space rather than refused: the only way one
    #     reaches here is a paste, and a paste that silently did
    #     nothing is worse than a paste that lands on one line.
    def self.escape(text : String) : String
      io = String::Builder.new(text.size + 8)
      slashes = 0 # the backslashes right before this character
      text.each_char do |ch|
        case ch
        when '\n', '\r'
          io << ' '
        when '|'
          io << '\\' if slashes.even?
          io << ch
        else
          io << ch
        end
        slashes = ch == '\\' ? slashes + 1 : 0
      end
      io.to_s
    end

    # Is the character at `index` preceded by an odd number of
    # backslashes?
    #
    # Odd, not "any": `\|` is an escaped pipe and `\\|` is an escaped
    # backslash followed by a live delimiter. Getting this wrong loses
    # the last cell of a row ending `\\|`, which is the sort of thing
    # nobody writes on purpose and every generator eventually emits.
    private def self.escaped?(chars : Array(Char), index : Int32) : Bool
      slashes = 0
      i = index - 1
      while i >= 0 && chars[i] == '\\'
        slashes += 1
        i -= 1
      end
      slashes.odd?
    end
  end
end
