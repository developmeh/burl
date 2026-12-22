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

    # A quote's, with their columns in `text`.
    def self.of(text : String) : Array(Brace)
      found = [] of Brace
      text.scan(WORD) { |m| found << Brace.new(m.begin(0), m.end(0), m[1]) }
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
        of(line).each do |brace|
          next if spans.any? { |(from, to)| brace.start < to && brace.stop > from }
          mark = heading && line[brace.stop..].blank?
          found << brace.copy_with(line: n, mark: mark)
        end
      end
      found
    end

    # The block with each word the caller gives a value for filled in. What
    # is filled in is never read again.
    def self.fill_block(text : String, & : String -> String?) : String
      lines = text.split('\n')
      # From the last, so the columns before one still stand.
      of_block(text).reverse_each do |brace|
        value = yield(brace.word) || next
        line = lines[brace.line]
        lines[brace.line] = "#{line[0, brace.start]}#{value}#{line[brace.stop..]}"
      end
      lines.join('\n')
    end

    # The columns of a line's code spans: a run of backticks to the next
    # run of as many. A run with no such match is text.
    private def self.code_spans(line : String) : Array({Int32, Int32})
      runs = [] of {Int32, Int32}
      line.scan(/`+/) { |m| runs << {m.begin(0), m.end(0)} }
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
