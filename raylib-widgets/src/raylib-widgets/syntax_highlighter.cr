module RaylibWidgets
  # A per-line lexical tokenizer for markdown *source*, for colouring
  # the raw text a user is editing.
  #
  # Deliberately not a markdown parser, and deliberately not built on
  # one. A real CommonMark parser (cmark-gfm, in burl's case) answers
  # "what does this document *mean*" -- a tree of blocks and inlines,
  # with the markers consumed and gone. That is the right tool for a
  # rendered *view*, and the wrong one for an editor caret: while you
  # are typing, the markers are the text, half of what is on screen is
  # syntactically incomplete, and every keystroke would re-parse the
  # whole document to colour one line. This does the other job --
  # lexical patterns, one line at a time, markers included in the token
  # they belong to -- and the two are complementary rather than
  # competing.
  #
  # Zero dependencies, like every other widget in this shard: it returns
  # `Symbol` kinds and column ranges, and knows nothing about raylib,
  # colours, fonts, or pixels. Mapping `:heading` to an actual colour is
  # the caller's business.
  #
  # Tokens returned are non-overlapping, in ascending column order, and
  # cover only the *interesting* spans -- everything a token does not
  # cover is ordinary text, which saves callers from having to filter a
  # stream of `:plain` runs back out and saves the specs from asserting
  # them.
  module SyntaxHighlighter
    # A half-open `[start_col, end_col)` character range of one line.
    # Columns, not bytes, matching `TextEditor`'s own `Pos#col`.
    record Token, start_col : Int32, end_col : Int32, kind : Symbol

    # `in_code_block` is the state to thread into the *next* line's
    # call. A fenced block spans lines, so a caller walking a document
    # top-down carries this along; a caller colouring one line in
    # isolation passes `false` and gets that line treated as prose.
    record Result, tokens : Array(Token), in_code_block : Bool

    # The number of leading `#` that still counts as a heading; a
    # seventh is literal text in CommonMark, and treating it as a
    # heading anyway would be a lie the moment the view-mode renderer
    # disagreed.
    MAX_HEADING_LEVEL = 6

    def self.tokenize(line : String, in_code_block : Bool = false) : Result
      tokens = [] of Token

      # A fence line belongs to the block either way -- opening or
      # closing -- so it is coloured as code and flips the state for
      # whatever comes next. Leading whitespace is allowed before it
      # (an indented fence inside a list item is still a fence).
      if fence?(line)
        tokens << Token.new(0, line.size, :code) unless line.empty?
        return Result.new(tokens, !in_code_block)
      end

      # Inside a fence nothing else is markup: a `#` or a `*` in a code
      # block is code, and colouring it as a heading is exactly the
      # kind of wrong a line-at-a-time tokenizer is prone to if it
      # forgets its state.
      if in_code_block
        tokens << Token.new(0, line.size, :code) unless line.empty?
        return Result.new(tokens, true)
      end

      # The whole line, markers included -- a heading is a block, and
      # colouring only the `##` while its text stays prose-coloured
      # reads as a stray artefact rather than as a heading.
      if heading_level(line)
        tokens << Token.new(0, line.size, :heading)
        return Result.new(tokens, false)
      end

      Result.new(inline_tokens(line), false)
    end

    private def self.fence?(line : String) : Bool
      line.lstrip.starts_with?("```")
    end

    # `#` through `######` followed by a space. The trailing space is
    # required, so `#hashtag` stays prose -- CommonMark says the same,
    # and it is the difference between colouring a heading and
    # colouring every tag someone writes mid-sentence.
    private def self.heading_level(line : String) : Int32?
      hashes = 0
      while hashes < line.size && line[hashes] == '#'
        hashes += 1
      end
      return nil if hashes == 0 || hashes > MAX_HEADING_LEVEL
      return nil unless hashes < line.size && line[hashes] == ' '
      hashes
    end

    # One left-to-right scan. Code spans are matched before emphasis,
    # so backticked `**text**` stays code rather than being split into
    # emphasis inside a code span; an opener with no closer on the same
    # line is not a token at all (it is text that may become markup
    # once the user types the other half).
    private def self.inline_tokens(line : String) : Array(Token)
      tokens = [] of Token
      i = 0
      while i < line.size
        case line[i]
        when '`'
          if close = line.index('`', i + 1)
            tokens << Token.new(i, close + 1, :code)
            i = close + 1
            next
          end
        when '*'
          if line[i + 1]? == '*'
            if close = line.index("**", i + 2)
              tokens << Token.new(i, close + 2, :emphasis)
              i = close + 2
              next
            end
          elsif (close = line.index('*', i + 1)) && close > i + 1
            tokens << Token.new(i, close + 1, :emphasis)
            i = close + 1
            next
          end
        when '_'
          if (close = line.index('_', i + 1)) && close > i + 1
            tokens << Token.new(i, close + 1, :emphasis)
            i = close + 1
            next
          end
        end
        i += 1
      end
      tokens
    end
  end
end
