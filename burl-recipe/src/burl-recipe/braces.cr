module BurlRecipe
  # A word in braces: its columns, the braces included, and the line of the
  # text it is on, counted from 0. `mark` is true for the one that ends a
  # heading line, as `{board}` does.
  record Brace, start : Int32, stop : Int32, word : String, line : Int32 = 0, mark : Bool = false

  # The words in braces a quote or a text block holds: what the linter
  # checks and the run fills, found in one place so they agree.
  module Braces
    WORD    = /\{([^{}]*)\}/
    HEADING = /\A\#{1,6}\s/

    # What can be a name, and what can be a row's column, which may hold
    # spaces and start with a digit.
    NAME   = /\A[\p{L}_][\p{L}\p{N}_]*\z/
    COLUMN = /\A[\p{L}\p{N}_]+(?: [\p{L}\p{N}_]+)*\z/

    # Whether braces holding `word` were meant to be filled: a name, a
    # field, or with `row` a column. Any other braces are text, as a JSON
    # object's or a regular expression's are.
    def self.fill?(word : String, row : Bool) : Bool
      word.matches?(row ? COLUMN : NAME) || !Fields.ref(word).nil?
    end

    # A quote's, with their columns in `text`.
    def self.of(text : String) : Array(Brace)
      found = [] of Brace
      each_match(text, WORD) { |from, to, m| found << Brace.new(from, to, m[1]) }
      found
    end

    # A text block's, line by line. Anything in backticks, or in a fence
    # inside the block, is written as it stands (REVIEW 2859 Q5), so it
    # has none.
    def self.of_block(text : String) : Array(Brace)
      found = [] of Brace
      fence = nil.as(String?)
      text.split('\n').each_with_index do |line, n|
        if open = fence
          fence = nil if Attach.closes?(line, open)
          next
        end
        next if fence = Attach.fence(line)
        spans = code_spans(line)
        heading = line.matches?(HEADING)
        ending = heading ? line.rstrip.size : 0
        span = 0
        of(line).each do |brace|
          # Both lists run left to right, so no span is passed twice.
          while span < spans.size && spans[span][1] <= brace.start
            span += 1
          end
          next if span < spans.size && spans[span][0] < brace.stop
          mark = heading && brace.stop >= ending
          found << brace.copy_with(line: n, mark: mark)
        end
      end
      found
    end

    # The block with each word the caller gives a value for filled in. What
    # is filled in is never read again.
    def self.fill_block(text : String, & : String -> String?) : String
      lines = text.split('\n')
      braces = of_block(text)
      # Asked from the last to the first; each line is then built once.
      values = braces.reverse.map { |brace| yield(brace.word) }.reverse!
      braces.zip(values).group_by { |(brace, _)| brace.line }.each do |n, filled|
        chars = lines[n].chars
        cursor = 0
        lines[n] = String.build do |io|
          filled.each do |(brace, value)|
            next unless value
            (cursor...brace.start).each { |at| io << chars[at] }
            io << value
            cursor = brace.stop
          end
          (cursor...chars.size).each { |at| io << chars[at] }
        end
      end
      lines.join('\n')
    end

    # Each match of *pattern* in *text* with its columns, counted on from
    # the match before: `MatchData#begin` counts from the start of a text
    # that holds more than ASCII.
    def self.each_match(text : String, pattern : Regex, & : Int32, Int32, Regex::MatchData ->) : Nil
      byte = 0
      column = 0
      text.scan(pattern) do |m|
        column += text.byte_slice(byte, m.byte_begin(0) - byte).size
        size = m[0].size
        yield column, column + size, m
        column += size
        byte = m.byte_end(0)
      end
    end

    # The columns of a line's code spans: a run of backticks to the next
    # run of as many. A run with no such match is text.
    private def self.code_spans(line : String) : Array({Int32, Int32})
      runs = [] of {Int32, Int32}
      each_match(line, /`+/) { |from, to, _| runs << {from, to} }
      spans = [] of {Int32, Int32}
      k = 0
      while k < runs.size
        from, to = runs[k]
        close = (k + 1...runs.size).find { |j| runs[j][1] - runs[j][0] == to - from }
        spans << {from, runs[close][1]} if close
        k = (close || k) + 1
      end
      spans
    end
  end
end
