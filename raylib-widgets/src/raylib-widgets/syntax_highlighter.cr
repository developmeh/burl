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
  # `#tokenize_code` is the one thing here that is not about markdown
  # source, and it is here rather than in a module of its own because it
  # is the same *kind* of thing: lexical patterns, one line at a time,
  # `Symbol` kinds and column ranges out. It colours the inside of a
  # fenced block once a parser has already decided where that block is,
  # which is the rendered view's job rather than the editor's — the two
  # entry points serve the two views, and share the token vocabulary.
  #
  # Zero dependencies, like every other widget in this shard: it returns
  # `Symbol` kinds and column ranges, and knows nothing about raylib,
  # colours, fonts, or pixels. Mapping `:heading` to an actual colour is
  # the caller's business.
  #
  # ## The vocabulary
  #
  # `#tokenize` emits `:heading`, `:strong`, `:emphasis`, `:marker` and
  # `:code`; `#tokenize_code` emits `:keyword`, `:string` and `:comment`.
  # Callers merge kinds of their own into the stream (burl adds `:link`
  # for its `[[wikilinks]]`, which are not a markdown construct), so the
  # list above is what this module *produces*, not what a caller may
  # have to colour.
  #
  # **`:strong` and `:emphasis` are two kinds and not one** (ticket
  # #155). They used to be one, on the reasonable-sounding grounds that
  # a lexer colouring source does not need to care which pair of markers
  # it found — and that was exactly what stopped a caller drawing
  # `**strong**` in a bold face while leaving `*emphasis*` alone, since
  # a rendered markdown view distinguishes them and an editing view that
  # cannot see the difference has no way to agree with it. A kind is
  # cheap; recovering the distinction from a column range afterwards
  # means re-lexing the line.
  #
  # `:marker` is a list item's bullet or number, and covers only the
  # marker itself — the item's text is prose and stays untokenized. That
  # is the opposite of `:heading`, which swallows its whole line, and
  # deliberately so: a rendered view colours a heading entire and a list
  # marker alone, so this matches what a caller has to draw.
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

    # The longest run of digits that still starts an ordered list item.
    # CommonMark's own limit, and it is the reason `1234567890. x` is
    # prose: without a bound, any line beginning with a long number and
    # a full stop -- a version string, a monetary amount, a row of data
    # pasted out of a spreadsheet -- would grow a list marker.
    MAX_ORDERED_DIGITS = 9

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

      # A list item's marker, then the item's own text scanned as prose.
      #
      # Scanning *past* the marker rather than from column 0 is the
      # substance of this, not an optimisation: `* item` opens with the
      # same character `*emphasis*` does, and a scan that started at
      # zero would either claim the bullet as half an emphasis run or
      # have to un-claim it afterwards. The marker is consumed first, so
      # the inline scanner never sees it -- and `- a * b * c` still gets
      # its emphasis, because only the bullet was taken.
      if marker = list_marker(line)
        tokens << Token.new(marker[0], marker[1], :marker)
        tokens.concat(inline_tokens(line, marker[1]))
        return Result.new(tokens, false)
      end

      Result.new(inline_tokens(line), false)
    end

    # Keywords, as one flat set shared by every language.
    #
    # This is the deliberate consequence of `#tokenize_code` being
    # language-*less* (see there). The set is the intersection of habit
    # rather than of any grammar: words that are keywords in most of the
    # languages that have them, and that almost never appear as an
    # ordinary identifier in the ones that do not. Words a language uses
    # as a *type name* or a common method (`string`, `int`, `new`,
    # `end`... ) are the risky half, and only the ones that are keywords
    # far more often than not are in here.
    #
    # A false positive is one word in the keyword colour inside a code
    # block, which is the cost this trades for not shipping a parser per
    # language; a false negative is one word in the block's base colour,
    # which is what the whole block looked like before any of this.
    # Neither can misplace a glyph, so the failure mode is cosmetic in
    # both directions -- which is what makes a shared set an acceptable
    # v1 at all.
    KEYWORDS = Set{
      "and", "as", "async", "await", "begin", "break", "case", "catch",
      "class", "const", "continue", "def", "defer", "elif", "else",
      "elsif", "end", "enum", "except", "extends", "false", "finally",
      "fn", "for", "from", "func", "function", "if", "import",
      "include", "interface", "lambda", "let", "module", "nil", "not",
      "null", "or", "package", "pass", "private", "protected", "public",
      "raise", "require", "return", "self", "static", "struct", "switch",
      "then", "this", "throw", "trait", "true", "try", "unless", "until",
      "use", "var", "when", "while", "with", "yield",
    }

    # One line *inside* a fenced code block, tokenized as code rather
    # than as markdown.
    #
    # **There is no language parameter, and that is the decision, not an
    # omission.** A fence's info string (```` ```crystal ````) is
    # available to callers and is deliberately not consulted: this module
    # is one tokenizer, and giving it a language would mean growing a
    # per-language table of keywords, comment markers and string rules —
    # a real piece of work, and a much larger one than colouring a fenced
    # block at all. So every fenced block is highlighted the same way,
    # whatever its tag says and whether it has one, and the rules below
    # are chosen to be the ones the widest set of languages agree on.
    #
    # Three kinds, in scan order, because the order *is* the disambiguation:
    #
    #   - `:comment` — `#` or `//` to end of line. A `#` inside a string
    #     is already consumed by the string, because whichever opens
    #     first wins.
    #   - `:string` — `"..."` or `'...'`, backslash escapes honoured. An
    #     opener with no closer on the same line is not a token, which is
    #     `#inline_tokens`' rule next door and for the same reason: half
    #     a construct should not colour the rest of the line.
    #   - `:keyword` — a whole word from `KEYWORDS`. Word runs are
    #     consumed entire, so the boundary check is free: `endif` and
    #     `my_end` are one run each and match nothing.
    #
    # Not a `Result`: a fenced block's extent is decided by the markdown
    # parser above this, so there is no cross-line state to thread.
    def self.tokenize_code(line : String) : Array(Token)
      tokens = [] of Token
      i = 0
      while i < line.size
        c = line[i]
        if c == '#' || (c == '/' && line[i + 1]? == '/')
          tokens << Token.new(i, line.size, :comment)
          return tokens
        elsif c == '"' || c == '\''
          if close = closing_quote(line, i, c)
            tokens << Token.new(i, close + 1, :string)
            i = close + 1
            next
          end
        elsif word_char?(c)
          run_end = i
          while run_end < line.size && word_char?(line[run_end])
            run_end += 1
          end
          tokens << Token.new(i, run_end, :keyword) if KEYWORDS.includes?(line[i...run_end])
          i = run_end
          next
        end
        i += 1
      end
      tokens
    end

    # The index of `quote`'s partner on this line, or nil if it has
    # none. A backslash escapes whatever follows it, so `"a\"b"` is one
    # string rather than two fragments.
    private def self.closing_quote(line : String, open : Int32, quote : Char) : Int32?
      i = open + 1
      while i < line.size
        return i if line[i] == quote
        i += line[i] == '\\' ? 2 : 1
      end
      nil
    end

    private def self.word_char?(c : Char) : Bool
      c.ascii_alphanumeric? || c == '_'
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

    # A list item's marker as a `[start_col, end_col)` pair, or nil for
    # a line that does not open one. Bullets (`-`, `*`, `+`) and ordered
    # markers (`1.`, `1)`) both, at any indent, since a nested item is
    # indented by definition and this module has no block context to
    # tell a deep nesting from an indented code block.
    #
    # **The space after the marker is required**, exactly as it is after
    # a heading's hashes and for the same reason: without it, `-x` and
    # every negative number would open a list, and a thematic break
    # (`---`) would be a bullet followed by prose. The marker itself is
    # returned, never the space -- a space has no ink, so including it
    # would only make the run boundaries harder to reason about.
    private def self.list_marker(line : String) : Tuple(Int32, Int32)?
      start = 0
      while start < line.size && (line[start] == ' ' || line[start] == '\t')
        start += 1
      end
      return nil unless c = line[start]?
      if c == '-' || c == '*' || c == '+'
        return nil unless line[start + 1]? == ' '
        return {start, start + 1}
      end
      return nil unless c.ascii_number?
      digits = start
      while digits < line.size && line[digits].ascii_number?
        digits += 1
      end
      return nil if digits - start > MAX_ORDERED_DIGITS
      return nil unless line[digits]? == '.' || line[digits]? == ')'
      return nil unless line[digits + 1]? == ' '
      {start, digits + 1}
    end

    # One left-to-right scan, from `from` -- which is past a list
    # marker when there was one, and 0 otherwise. Code spans are matched
    # before emphasis, so backticked `**text**` stays code rather than
    # being split into emphasis inside a code span; an opener with no
    # closer on the same line is not a token at all (it is text that may
    # become markup once the user types the other half).
    #
    # A doubled marker is tried before a single one in both flavours, so
    # `**x**` is one `:strong` rather than a `*` and an `*x*`, and the
    # same for `__x__`. That ordering was already here for `*`; `_` now
    # has it too, which incidentally fixes a real off-by-two -- `__x__`
    # used to come back as `{1, 5}`, the *inner* underscores, because
    # the single-marker rule matched first and the outer pair was left
    # as prose either side of it.
    private def self.inline_tokens(line : String, from : Int32 = 0) : Array(Token)
      tokens = [] of Token
      i = from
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
              tokens << Token.new(i, close + 2, :strong)
              i = close + 2
              next
            end
          elsif (close = line.index('*', i + 1)) && close > i + 1
            tokens << Token.new(i, close + 1, :emphasis)
            i = close + 1
            next
          end
        when '_'
          if line[i + 1]? == '_'
            if close = line.index("__", i + 2)
              tokens << Token.new(i, close + 2, :strong)
              i = close + 2
              next
            end
          elsif (close = line.index('_', i + 1)) && close > i + 1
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
