module BurlRecipe
  # The table, text block or code fence under a step whose line ends in `:`
  # (ADR-0064, section 3). Each sits indented deeper than the step. A Data
  # Table is consecutive `|` rows; a text block runs from one `"""` line to
  # the next, whatever is between them; a code fence opens and closes as
  # markdown's does.
  module Attach
    QUOTES = %(""")
    FENCE  = /\A\s*(`{3,}|~{3,})([^`]*|(?<=~)[^~].*)\z/

    # The marker `line` opens a code fence with, or nil when it opens none.
    def self.fence(line : String) : String?
      line.match(FENCE).try(&.[1])
    end

    # Whether `line` closes a fence opened with `marker`: at least as many
    # of the same mark, and nothing after them.
    def self.closes?(line : String, marker : String) : Bool
      stripped = line.strip
      stripped.size >= marker.size && stripped.each_char.all?(&.== marker[0])
    end

    # What sits under the step at `i`, and the index of the first line
    # after it.
    def self.read(reader : Parser::Reader, i : Int32, indent : Int32) : {Attached?, Int32}
      j = next_line(reader, i + 1)
      if j && deeper?(reader.text(j), indent)
        stripped = reader.text(j).strip
        return table(reader, j, indent) if stripped.starts_with?('|')
        return text(reader, j) if stripped.starts_with?(QUOTES)
        fence(stripped).try { |marker| return fenced(reader, j, marker) }
      end
      n = reader.number(i)
      reader.problem(n, 0, reader.text(i).size,
        "Put a table or a \"\"\" text block under this step, indented deeper, or remove the : at its end",
        j.try { |at| deepen(reader, at, indent) })
      {nil, i + 1}
    end

    # The fix for a table or text block level with, or above, the step
    # whose `:` it follows: indented two deeper than the step. A text
    # block keeps its own lines' indentation, moved by the same amount;
    # one the note ends inside has no fix, since where it ends is a guess.
    private def self.deepen(reader : Parser::Reader, j : Int32, indent : Int32) : Edit?
      depth = indent + 2
      stripped = reader.text(j).strip
      if stripped.starts_with?('|')
        stop = (j...reader.size).find { |k| !reader.text(k).strip.starts_with?('|') } || reader.size
        rows = (j...stop).map { |k| reader.text(k) }
        return nil if rows.any? { |row| Fix.tab?(row) }
        Edit.new(reader.number(j), rows.map { |row| " " * depth + row.lstrip })
      elsif stripped.starts_with?(QUOTES) || fence(stripped)
        marker = fence(stripped)
        close = (j + 1...reader.size).find do |k|
          marker ? closes?(reader.text(k), marker) : reader.text(k).strip == QUOTES
        end
        return nil unless close
        lines = (j..close).map { |k| reader.text(k) }
        return nil if lines.any? { |line| Fix.tab?(line) }
        open = lines.first
        shift = " " * (depth - (open.size - open.lstrip.size))
        Edit.new(reader.number(j), lines.map { |line| line.strip.empty? ? line : shift + line })
      end
    end

    private def self.next_line(reader : Parser::Reader, from : Int32) : Int32?
      (from...reader.size).find { |j| !reader.text(j).strip.empty? }
    end

    private def self.deeper?(raw : String, indent : Int32) : Bool
      raw.size - raw.lstrip.size > indent
    end

    # The first row names the fields. A later row with a different number
    # of cells is marked, and kept as written.
    private def self.table(reader : Parser::Reader, j : Int32, indent : Int32) : {DataTable, Int32}
      first = reader.number(j)
      rows = [] of Array(String)
      while j < reader.size && deeper?(reader.text(j), indent) && reader.text(j).strip.starts_with?('|')
        row = cells(reader.text(j).strip)
        if (fields = rows.first?) && row.size != fields.size
          reader.problem(reader.number(j), 0, reader.text(j).size,
            "Give this row #{fields.size} #{fields.size == 1 ? "cell" : "cells"}, one for each field the first row names; it has #{row.size}")
        end
        rows << row
        j += 1
      end
      {DataTable.new(first, rows.first, rows[1..]), j}
    end

    private def self.cells(row : String) : Array(String)
      inner = row.lchop('|')
      inner = inner.rchop('|') if inner.ends_with?('|')
      inner.split('|').map(&.strip)
    end

    # The text between the quote lines, with the opening line's indentation
    # taken off each line, as Gherkin does. A block the note ends inside is
    # marked at its opening line, and holds everything after it.
    private def self.text(reader : Parser::Reader, j : Int32) : {DocString, Int32}
      open = reader.text(j)
      margin = open.size - open.lstrip.size
      format = open.strip.lchop(QUOTES).strip.presence
      body = [] of String
      k = j + 1
      while k < reader.size && reader.text(k).strip != QUOTES
        body << unindented(reader.text(k), margin)
        k += 1
      end
      if k >= reader.size
        reader.problem(reader.number(j), margin, open.size, "Close this text block with a line holding only \"\"\"")
      end
      {DocString.new(reader.number(j), format, body.join('\n')), {k + 1, reader.size}.min}
    end

    # The lines of a code fence, its own indentation taken off each. One the
    # note ends inside is marked, as a text block is.
    private def self.fenced(reader : Parser::Reader, j : Int32, marker : String) : {DocString, Int32}
      open = reader.text(j)
      margin = open.size - open.lstrip.size
      k = j + 1
      body = [] of String
      while k < reader.size && !closes?(reader.text(k), marker)
        body << unindented(reader.text(k), margin)
        k += 1
      end
      if k >= reader.size
        reader.problem(reader.number(j), margin, open.size, "Close this code fence with a line holding only #{marker}")
      end
      info = open.strip.lchop(marker).strip.presence
      {DocString.new(reader.number(j), info, body.join('\n'), marker), {k + 1, reader.size}.min}
    end

    private def self.unindented(line : String, margin : Int32) : String
      line[0, margin].blank? ? line[{margin, line.size}.min..] : line.lstrip
    end
  end
end
