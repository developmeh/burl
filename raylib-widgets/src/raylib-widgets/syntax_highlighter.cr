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
  # fenced block once something has already decided where that block is.
  #
  # That "something" used to be only a rendered view's parser, and this
  # note used to say the two entry points served the two views. They
  # serve one document: `#tokenize` itself decides where a fence is —
  # that is what `Result#in_code_block` is — so a caller walking a
  # buffer top-down can hand the lines between the fences straight to
  # `#tokenize_code`, and burl's editor does (`BodyTokens.for_lines`,
  # ticket #157). The division of labour is which *language* a line is
  # in, not which view is asking.
  #
  # Since ticket #160 `#tokenize_code` takes a `Language`, and the
  # `LANGUAGES` table beside it is the second thing in this module that
  # is not about markdown. It is here for the same reason and by the
  # same rule: a profile is a set of words, some comment markers, some
  # quote characters and some paired delimiters, which is a lexer's
  # vocabulary and not a renderer's. A caller with a fence tag or a
  # file extension asks
  # `#language` what it means; nothing about a colour, a font or a pixel
  # crosses this boundary in either direction.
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
  # **A thematic break (`---`, `***`, `___`) is `:marker` too, whole
  # line, and is deliberately not a kind of its own** (ticket #157). The
  # argument is the one burl already made when an `http` URL joined
  # `[[wikilinks]]` under `:link` rather than getting a `:url`: a new
  # kind has to be given a colour by every caller, and the honest colour
  # here is the one `:marker` already has. burl's rendered view draws a
  # bullet and a horizontal rule in the *same* constant (`MD_MARKER`),
  # so a second kind would be two names for one colour, forking every
  # `case` that touches either into arms that must stay identical. A
  # caller that some day wants them apart re-reads the line; a caller
  # that wants them together — which is every caller today — gets that
  # for free.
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

    # `in_code_block` and `paragraph` are the state to thread into the
    # *next* line's call. A fenced block spans lines, so a caller
    # walking a document top-down carries the first along; a caller
    # colouring one line in isolation passes `false` for both and gets
    # that line treated as prose outside any block.
    #
    # `paragraph` says this line is paragraph text — which is the only
    # thing that makes the line *below* it ambiguous. `---` under a
    # paragraph is a setext h2 underline; anywhere else it is a thematic
    # break, and CommonMark says the underline wins when both readings
    # fit. See `#thematic_break` for what that costs and what it
    # deliberately does not attempt.
    record Result, tokens : Array(Token), in_code_block : Bool, paragraph : Bool = false

    # `#tokenize_code`'s answer: one line's tokens, plus the `Delimiter`
    # still open at the end of it -- a `/*` with no `*/` yet, a `"""`
    # docstring still running -- or nil for a line that ends cleanly.
    # The caller threads `open` into the next line's call, exactly the
    # way it already threads `Result#in_code_block`.
    #
    # A record of its own rather than a fourth field on `Result`, and
    # not out of caution: the two travel through the same loop but they
    # are not the same state. `Result`'s fields describe *markdown* --
    # which block the line is in, and what was above it -- and are
    # answered by `#tokenize`, which never looks inside a fence. This one
    # describes the language *in* the fence, is answered by
    # `#tokenize_code`, and has no meaning outside one. Folding them
    # together would mean `#tokenize` carrying a field it cannot compute
    # and `#tokenize_code` carrying two it cannot, which is a pass-
    # through wearing the costume of state.
    #
    # Both are records with defaulted fields for the same reason: the
    # next kind of cross-line state joins whichever of the two it
    # actually belongs to, by adding a field, without touching a call
    # site that has no opinion about it.
    record CodeResult, tokens : Array(Token), open : Delimiter? = nil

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

    # The shortest run of `-`, `_` or `*` that is a thematic break, and
    # the deepest indent a block-level construct may still start at.
    # Both are CommonMark's: `--` is prose, and four spaces opens an
    # indented code block instead, which is why a `    ---` is left
    # alone here.
    MIN_BREAK_RUN    = 3
    MAX_BLOCK_INDENT = 3

    def self.tokenize(line : String, in_code_block : Bool = false,
                      after_paragraph : Bool = false) : Result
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

      # A thematic break, before the list marker below it: `- - -` opens
      # with exactly what a bullet does, and CommonMark resolves that
      # tie the same way round (a break wins over a list item).
      #
      # `after_paragraph` is the setext carve-out, and it is checked
      # first because CommonMark says the underline wins: `Foo` then
      # `---` is an h2, not a paragraph and a rule.
      if run = thematic_break(line)
        return Result.new(tokens, false) if after_paragraph && setext_underline?(line)
        tokens << Token.new(run[0], run[1], :marker)
        return Result.new(tokens, false)
      end

      # A setext underline that is *not* also a thematic break -- `===`,
      # or a `-` run shorter than `MIN_BREAK_RUN`. No token either way;
      # what this branch is for is `paragraph` going false, so that a
      # `---` on the line *after* an underline is read as the break it
      # is rather than as a second underline.
      return Result.new(tokens, false) if after_paragraph && setext_underline?(line)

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

      # The only line kind that leaves `paragraph` true, which is what
      # makes the setext check above narrow: everything with a block
      # marker of its own has already returned false. A blank line and a
      # block quote are the two that fall through to here and must not
      # -- `> quoted` then `---` is a quote and a rule in CommonMark,
      # not an h2, and `>` is the one block construct this module has no
      # other reason to know about.
      Result.new(inline_tokens(line), false, paragraph?(line))
    end

    # Whether a `---` on the *next* line would be this line's setext
    # underline rather than a rule of its own.
    private def self.paragraph?(line : String) : Bool
      return false if line.blank?
      indent = indent_of(line)
      return false if indent > MAX_BLOCK_INDENT
      line[indent]? != '>'
    end

    # The `[start_col, end_col)` of a thematic break's run, trailing
    # whitespace excluded, or nil for a line that is not one.
    #
    # CommonMark's rule exactly: up to `MAX_BLOCK_INDENT` spaces, then
    # `MIN_BREAK_RUN` or more of one of `-`, `_`, `*`, with any number
    # of spaces or tabs between them and nothing else on the line. The
    # spaces are what make `- - -` a break rather than a bullet, and the
    # "nothing else" is what keeps `--- a` and a `|---|---|` table rule
    # out.
    #
    # Trailing whitespace is excluded for the reason `#list_marker`
    # gives about the space after a bullet: a space has no ink, so a
    # token covering one only makes the run boundaries harder to reason
    # about.
    private def self.thematic_break(line : String) : Tuple(Int32, Int32)?
      start = indent_of(line)
      return nil if start > MAX_BLOCK_INDENT
      return nil unless c = line[start]?
      return nil unless c == '-' || c == '_' || c == '*'
      run = 0
      last = start
      i = start
      while i < line.size
        ch = line[i]
        if ch == c
          run += 1
          last = i
        elsif ch != ' ' && ch != '\t'
          return nil
        end
        i += 1
      end
      return nil if run < MIN_BREAK_RUN
      {start, last + 1}
    end

    # Whether the line could be a setext heading's underline -- a run of
    # `=` or a run of `-`, alone on the line.
    #
    # **No internal spaces**, and that is the whole reason this module
    # can settle the ambiguity at all rather than guessing. `Foo` then
    # `---` is an h2 and `Foo` then `- - -` is a paragraph and a rule,
    # because a setext underline is one unbroken run and a thematic
    # break is not required to be. So the only lines this has to be shy
    # about are the tight `-` runs; `***`, `___` and every spaced form
    # are unambiguous wherever they appear.
    #
    # What this deliberately does **not** do is decide whether the line
    # above really was a paragraph in the *block* sense. A `---` under a
    # list item's continuation line, under a table row, or under a
    # lazily-continued quote is a thematic break in CommonMark and is
    # read as an underline here, so it stays uncoloured. That direction
    # of error is the safe one and was chosen on purpose: an uncoloured
    # rule is a construct the editing view has nothing to say about,
    # which is where every construct started, while a *coloured* setext
    # underline would be this view asserting something the rendered view
    # visibly contradicts. Getting the remaining cases right needs block
    # context, and block context is what this module is defined by not
    # having.
    private def self.setext_underline?(line : String) : Bool
      start = indent_of(line)
      return false if start > MAX_BLOCK_INDENT
      return false unless c = line[start]?
      return false unless c == '-' || c == '='
      i = start
      while i < line.size && line[i] == c
        i += 1
      end
      while i < line.size && (line[i] == ' ' || line[i] == '\t')
        i += 1
      end
      i == line.size
    end

    # The column of the first character that is not a space or a tab.
    private def self.indent_of(line : String) : Int32
      i = 0
      while i < line.size && (line[i] == ' ' || line[i] == '\t')
        i += 1
      end
      i
    end

    # Keywords, as one flat set belonging to no language in particular.
    #
    # This is the set `#tokenize_code` used to have *instead* of a
    # language, and it is still what an unrecognised or absent tag gets
    # (`SHARED` below). The words are the intersection of habit rather
    # than of any grammar: ones that are keywords in most of the
    # languages that have them, and that almost never appear as an
    # ordinary identifier in the ones that do not. Words a language uses
    # as a *type name* or a common method (`string`, `int`, `new`,
    # `end`... ) are the risky half, and only the ones that are keywords
    # far more often than not are in here.
    #
    # A false positive is one word in the keyword colour inside a code
    # block; a false negative is one word in the block's base colour,
    # which is what the whole block looked like before any of this.
    # Neither can misplace a glyph, so the failure mode is cosmetic in
    # both directions -- which is what makes a set with no language
    # behind it an honest *fallback*, even though it was never a
    # convincing answer for a block that says what it is.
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

    # A construct that opens with one string and closes with another,
    # and is under no obligation to do both on the same line: `/*` and
    # `*/`, Python's `"""`, Nix's `''`, Go's backtick raw string.
    #
    # This is the one part of a profile that needs the *caller* to carry
    # something, which is why it arrived long after the other four
    # fields (ticket #165), and why it is a record rather than a pair of
    # strings. `kind` is here because a block is not always a comment:
    # `/* */` is grey and `"""` is a string, and a caller made to infer
    # that from the delimiter would be re-deciding per language exactly
    # what this table exists to state once.
    #
    # **`after_word` is false only where an opener that ignored its left
    # neighbour would be worse than no colouring at all**, and exactly
    # one delimiter in the table needs it. Nix identifiers may contain
    # `'`, so `foo''` is one identifier and not an identifier followed
    # by a string opener -- and `NIX` exists *because* of that
    # apostrophe rule, so an opener that forgot it would re-introduce
    # the bug the profile was added to fix, now running to the end of
    # the block instead of the end of the line. It is not the default,
    # because the common case is the other way round: `f"""..."""` and
    # `x/*why*/y` both open directly after a word character and both
    # are ordinary.
    record Delimiter,
      open : String,
      close : String,
      kind : Symbol,
      after_word : Bool = true

    # Everything `#tokenize_code` needs to know about one language, and
    # nothing else: the words that are keywords, the markers that open a
    # comment, the characters that open a string, and the paired
    # delimiters that open something one line may not finish.
    #
    # These fields, because these are what actually differ between the
    # languages people put in a fenced block. SQL's `--` and Crystal's
    # `#` are not the same comment; SQL's `#` is not a comment at all;
    # Nix has no single-quoted string; CSS's *only* comment is `/* */`.
    # Those are the differences a reader notices when they are wrong,
    # and they are cheap to describe.
    #
    # **`blocks` is the field this table used to say it could not
    # have** (ticket #165). The note here listed "block comments
    # spanning lines" beside nested comments, heredocs and
    # interpolation, as things a line-at-a-time lexer must not promise.
    # The other three still are. That one was never a grammar problem,
    # only a state problem, and the state is one nilable field carried
    # in a loop the caller already runs. What is deliberately still
    # *not* here is anything that needs a parse: nesting (Rust's
    # `/* /* */ */` closes at the first `*/` here), escapes inside a
    # block, and any delimiter whose meaning depends on what came
    # before it.
    #
    # `case_insensitive` exists for exactly one language in the table and
    # is still a field rather than a special case: SQL is conventionally
    # shouted, and a keyword set that only matched `select` would leave
    # every real query in the block's base colour, which is the failure
    # this whole change is about.
    #
    # Zero dependencies, like the rest of the shard: `String`, `Char`,
    # `Set` and `Bool`. Nothing here knows what a colour is.
    record Language,
      name : String,
      keywords : Set(String),
      line_comments : Array(String),
      quotes : Array(Char),
      case_insensitive : Bool = false,
      blocks : Array(Delimiter) = [] of Delimiter

    # `/* ... */`, which most of the profiles below share and none of
    # them owns. Named once rather than written out per language for the
    # reason `KEYWORDS` is one set: it is the same construct in every
    # one of them, and a copy per profile is a place for one of them to
    # quietly grow a different answer.
    BLOCK_COMMENT = Delimiter.new("/*", "*/", :comment)

    # The profile a fence with no tag, or a tag nothing here recognises,
    # is coloured by — the shared `KEYWORDS`, `#` and `//` comments,
    # `"` and `'` strings.
    #
    # **These are exactly the rules `#tokenize_code` had before it took a
    # language at all**, which is what makes an unknown extension degrade
    # to the previous behaviour rather than to no highlighting. That is
    # the property worth stating out loud, because it is what lets a
    # small table be honest: burl does not have to know a language to
    # keep colouring a block, it only does *better* when it does.
    #
    # **`blocks` stays empty here, and that is not an omission** (ticket
    # #165). It is the one field a fallback must not guess at: a `/*` in
    # a language nothing recognised might be a comment or might be a
    # glob, and the cost of being wrong is not one miscoloured word but
    # every remaining line of the block in comment grey until something
    # happens to contain `*/`. Every other field's failure mode is one
    # token; this one's is the rest of the block, so it is the field
    # that only a named language may set. Keeping it empty is also what
    # keeps this profile byte-for-byte the pre-#160 rules, which
    # `.language` above and its spec both rest on.
    SHARED = Language.new("shared", KEYWORDS, ["#", "//"], ['"', '\''])

    # Crystal. `#` comments, `"` strings and `'` character literals.
    #
    # Keywords that end in `?` or `!` (`is_a?`, `responds_to?`) are left
    # out rather than written down and never matched: `#word_char?` stops
    # a run at the punctuation, so a run is `is_a` and the entry would be
    # dead weight that reads like a rule.
    CRYSTAL = Language.new("crystal", Set{
      "abstract", "alias", "annotation", "as", "asm", "begin", "break",
      "case", "class", "def", "do", "else", "elsif", "end", "ensure",
      "enum", "extend", "false", "for", "fun", "if", "in", "include",
      "instance_sizeof", "lib", "macro", "module", "next", "nil", "of",
      "out", "pointerof", "private", "protected", "require", "rescue",
      "return", "select", "self", "sizeof", "struct", "super", "then",
      "true", "type", "typeof", "uninitialized", "union", "unless",
      "until", "verbatim", "when", "while", "with", "yield",
    }, ["#"], ['"', '\''])

    # Python. `#` comments; `"` and `'` both open strings, and **the
    # triple forms are `blocks`** (ticket #165).
    #
    # This entry used to be the module's standing apology. It said the
    # triple forms were not recognised, so a `"""docstring"""` on one
    # line came out as an empty string, its text, and another empty
    # string, and one spanning lines was not coloured at all — "a line
    # lexer cannot do better, and the alternative was leaving the
    # language out". The first half of that was true and the second was
    # the thing worth doubting: a line lexer *can* do better as soon as
    # its caller carries one field, and Python is the language that
    # makes the case, because a docstring is the first thing in most
    # files anybody pastes.
    #
    # Both triples, `"""` and `'''`, and both are listed before nothing
    # else needs ordering — `#block_at` tries `blocks` before `quotes`,
    # so the triple always wins over the single it starts with.
    PYTHON = Language.new("python", Set{
      "and", "as", "assert", "async", "await", "break", "class",
      "continue", "def", "del", "elif", "else", "except", "False",
      "finally", "for", "from", "global", "if", "import", "in", "is",
      "lambda", "None", "nonlocal", "not", "or", "pass", "raise",
      "return", "True", "try", "while", "with", "yield",
    }, ["#"], ['"', '\''], blocks: [
      Delimiter.new("\"\"\"", "\"\"\"", :string),
      Delimiter.new("'''", "'''", :string),
    ])

    # SQL, case-insensitively, with `--` comments.
    #
    # The two things this gets right that `SHARED` gets backwards are the
    # whole reason a table exists: `--` is a comment here and prose there,
    # and `#` is prose here and a comment there. A `.sql` note coloured by
    # the shared rules has its comments in the base colour and the rest of
    # a line after the first `#` in comment grey.
    #
    # `"` is an *identifier* quote in standard SQL rather than a string
    # one, and is listed anyway. Colouring `"user name"` as a string is a
    # false positive of the same cosmetic class every other entry here
    # accepts, and dropping it would leave quoted identifiers in the base
    # colour while their obvious neighbour `'text'` was coloured — which
    # reads as a bug rather than as a rule.
    #
    # `/* ... */` used to be excluded here with the words "it spans
    # lines, and this lexer does not". It does now (ticket #165), and
    # SQL is where a block comment is most often a commented-*out*
    # query rather than prose — the case where leaving it in the base
    # colour reads as live SQL.
    SQL = Language.new("sql", Set{
      "add", "all", "alter", "and", "as", "asc", "begin", "between",
      "by", "case", "cast", "check", "column", "commit", "constraint",
      "create", "cross", "default", "delete", "desc", "distinct", "drop",
      "else", "end", "exists", "foreign", "from", "full", "group",
      "having", "if", "in", "index", "inner", "insert", "into", "is",
      "join", "key", "left", "like", "limit", "natural", "not", "null",
      "offset", "on", "or", "order", "outer", "pragma", "primary",
      "references", "returning", "right", "rollback", "select", "set",
      "table", "then", "transaction", "trigger", "union", "unique",
      "update", "using", "values", "view", "when", "where", "with",
    }, ["--"], ['"', '\''], case_insensitive: true, blocks: [BLOCK_COMMENT])

    # Nix. `#` comments, `"` strings — and **no `'`**, which is the
    # entry that earns its place: Nix's other string is the doubled
    # `''...''`, so a lone apostrophe is an ordinary identifier
    # character (`foo'`) and treating it as a quote opener is how the
    # shared rules turn the rest of a line pink.
    #
    # **That other string is now a block** (ticket #165), which matters
    # more here than anywhere else in the table: a nixpkgs derivation is
    # mostly `buildPhase = '' ... '';`, so the uncoloured case was most
    # of the file rather than an occasional docstring.
    #
    # `after_word: false` is the half that keeps the original entry
    # true. `foo''` is a legal Nix identifier, and an opener that took
    # it would turn the rest of the *block* into a string — the same bug
    # this profile exists to fix, one order of magnitude worse. What is
    # still not honoured is the escape `''${`, which contains the
    # closer: the string ends early and its tail is left plain, which is
    # the direction this module errs in everywhere else.
    NIX = Language.new("nix", Set{
      "assert", "builtins", "else", "false", "if", "import", "in",
      "inherit", "let", "null", "or", "rec", "then", "true", "with",
    }, ["#"], ['"'], blocks: [Delimiter.new("''", "''", :string, after_word: false)])

    # POSIX shell and bash. `#` comments, `"` and `'` strings.
    #
    # Shell keywords only — `if`/`fi`/`case`/`esac` and the loop words.
    # Builtins and common commands (`echo`, `cd`, `set`) are deliberately
    # absent: they are ordinary words in every other position on the
    # line, and a table that coloured them would light up half of a
    # script.
    SHELL = Language.new("shell", Set{
      "break", "case", "continue", "do", "done", "elif", "else", "esac",
      "exit", "export", "fi", "for", "function", "if", "in", "local",
      "readonly", "return", "shift", "then", "until", "while",
    }, ["#"], ['"', '\''])

    # Tag or extension to profile. Both spellings of each language, since
    # the same table answers a fence's info string (```` ```crystal ````)
    # and a code note's extension (`.cr`) — they are one question asked by
    # two callers, and a note whose extension is `.cr` and a block tagged
    # `crystal` had better look the same.
    #
    # **Five languages, and the shortness is the design.** The first four
    # are what this repository is written in, which is the only set whose
    # keywords anybody here can check against real files rather than
    # against memory; Python is the fifth because it is the language a
    # person is most likely to paste. Everything else falls to `SHARED`
    # and looks exactly as it did before, so the table can grow one
    # verified language at a time instead of arriving as a wall of
    # half-remembered grammars.
    LANGUAGES = {
      "cr"      => CRYSTAL,
      "crystal" => CRYSTAL,
      "py"      => PYTHON,
      "python"  => PYTHON,
      "sql"     => SQL,
      "nix"     => NIX,
      "sh"      => SHELL,
      "bash"    => SHELL,
      "zsh"     => SHELL,
      "shell"   => SHELL,
    }

    # The profile for a fence tag or a file extension, `SHARED` for
    # anything this does not recognise and for nothing at all.
    #
    # Takes both spellings a caller might hold — `"cr"`, `".cr"`,
    # `"Crystal"` — because the two callers genuinely have different
    # strings: a fence's info string is whatever the user typed after the
    # backticks, and an extension is conventionally written with its dot.
    # Normalising here rather than at each call site is what stops the
    # two from drifting into disagreeing about `.CR`.
    #
    # Nil-in is a real case and not a defensive check: a bare fence has no
    # tag, and a note that has never been given an extension has no
    # extension.
    def self.language(tag : String?) : Language
      return SHARED unless tag
      key = tag.strip.downcase.lchop('.')
      LANGUAGES[key]? || SHARED
    end

    # The info string off a fence line (```` ```crystal ```` → `"crystal"`),
    # or nil for a bare fence. Nil for a line that is not a fence at all,
    # too, so a caller can ask without testing first.
    #
    # Here rather than in the caller because it is the same lexical job
    # `#fence?` already does one line above, and because a *rendered*
    # view gets this from its markdown parser instead (burl's reading
    # view reads cmark's `fence_info`). Two views, two sources, one
    # answer — and the way to keep it one answer is for both to hand
    # what they found to `#language` above rather than each deciding
    # what a tag means.
    #
    # The first word only, matching what every markdown renderer does
    # with ```` ```crystal linenos ````: the info string may carry more
    # than a language, and the language is the part they all agree on.
    def self.fence_language(line : String) : String?
      stripped = line.lstrip
      return nil unless stripped.starts_with?("```")
      info = stripped.lchop("```").lstrip
      # A closing fence is `` ``` `` and nothing else, but an *opening*
      # one may be written with more than three backticks -- and the
      # extra ones are fence, not tag. Dropped before the first word is
      # taken, so ````` ````crystal ````` reads as `crystal` rather than
      # as a language called `` `crystal ``.
      info = info.lstrip('`').lstrip
      stop = 0
      while stop < info.size && !info[stop].ascii_whitespace?
        stop += 1
      end
      return nil if stop == 0
      info[0, stop]
    end

    # One line *inside* a fenced code block, tokenized as code rather
    # than as markdown, under `language`'s rules.
    #
    # **`language` used to not exist, and its absence used to be argued
    # for here.** The argument was that one tokenizer with a set of rules
    # the widest range of languages agree on beats a per-language table
    # nobody would keep current, and it was a reasonable v1 — but it made
    # a fence's tag decorative, and ticket #160 is a request for the
    # opposite: a note that *is* a source file, whose extension is what
    # picks the highlighting. So a fence's info string and a note's
    # extension are now both read, both through `#language`, and a tag
    # nothing recognises still lands on `SHARED`, which is the rules that
    # argument produced. The old behaviour is the floor rather than the
    # ceiling.
    #
    # Four rules, in scan order, because the order *is* the
    # disambiguation:
    #
    #   - a `language.blocks` delimiter — its own `kind`, from the opener
    #     to past its closer, or to the end of the line with the
    #     delimiter handed back in `CodeResult#open` when the closer is
    #     not on this line. **Checked first**, which is the whole reason
    #     Python's `"""` is one string rather than two empty ones and its
    #     text between them: `"` also opens a string, and the longer
    #     opener has to be tried before the shorter one it starts with.
    #   - `:comment` — one of `language.line_comments` to end of line. A
    #     marker inside a string is already consumed by the string,
    #     because whichever opens first wins.
    #   - `:string` — a `language.quotes` character and its partner,
    #     backslash escapes honoured. An opener with no closer on the same
    #     line is not a token, which is `#inline_tokens`' rule next door
    #     and for the same reason: half a construct should not colour the
    #     rest of the line.
    #   - `:keyword` — a whole word from `language.keywords`. Word runs
    #     are consumed entire, so the boundary check is free: `endif` and
    #     `my_end` are one run each and match nothing.
    #
    # **A block delimiter is the one construct here that may outlive its
    # line, and that is a deliberate exception to the rule the bullet
    # above states** (ticket #165). An unclosed `'` is not a token
    # because a half-typed quote is the ordinary state of a line being
    # edited, and colouring to the end of it would flicker on every
    # keystroke; an unclosed `/*` is not half-typed, it is a block
    # comment whose closer is three lines down, and leaving it plain is
    # what the reading view does not do. The difference is that the
    # caller can *tell* the two apart — it threads `open`, and a line
    # tokenized in isolation passes nil and gets the old behaviour
    # exactly.
    #
    # `open` and `CodeResult` are why this returns a record now. It used
    # to return a bare `Array(Token)` and this note used to argue for
    # that: a fenced block's extent is decided by whatever walked the
    # document above, so there was no cross-line state to thread. There
    # is one piece of it now, it is a different piece from the two
    # `Result` carries, and `CodeResult` says which. A *code note* — a
    # note whose whole body is one block — has no fence to find at all,
    # and its caller passes every line and threads `open` through all of
    # them.
    def self.tokenize_code(line : String, language : Language = SHARED,
                           open : Delimiter? = nil) : CodeResult
      tokens = [] of Token
      i = 0

      # Continuing a block opened on an earlier line. Its closer may be
      # anywhere, including column 0 — a lone `*/` — and until it turns
      # up the whole line is one token of the delimiter's kind. An empty
      # line inside a block gets no token at all, matching what every
      # other branch in this module does with an empty line rather than
      # emitting a zero-width span for callers to filter out.
      if delimiter = open
        if close = closing_delimiter(line, 0, delimiter)
          tokens << Token.new(0, close, delimiter.kind)
          i = close
        else
          tokens << Token.new(0, line.size, delimiter.kind) unless line.empty?
          return CodeResult.new(tokens, delimiter)
        end
      end

      while i < line.size
        c = line[i]
        if delimiter = block_at(line, i, language)
          if close = closing_delimiter(line, i + delimiter.open.size, delimiter)
            tokens << Token.new(i, close, delimiter.kind)
            i = close
            next
          end
          tokens << Token.new(i, line.size, delimiter.kind)
          return CodeResult.new(tokens, delimiter)
        elsif comment_at?(line, i, language)
          tokens << Token.new(i, line.size, :comment)
          return CodeResult.new(tokens)
        elsif language.quotes.includes?(c)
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
          tokens << Token.new(i, run_end, :keyword) if keyword?(line[i...run_end], language)
          i = run_end
          next
        end
        i += 1
      end
      CodeResult.new(tokens)
    end

    # The `language.blocks` delimiter opening at `at`, or nil.
    #
    # First match wins, so a profile listing two delimiters that share a
    # prefix must list the longer one first — the same rule
    # `#inline_tokens` follows for `**` before `*`. Nothing in the table
    # does today; the ordering is stated so the first profile that needs
    # it does not have to rediscover why its shorter delimiter ate the
    # longer one.
    private def self.block_at(line : String, at : Int32, language : Language) : Delimiter?
      language.blocks.each do |delimiter|
        next unless match_at?(line, at, delimiter.open)
        next if !delimiter.after_word && at > 0 && word_char?(line[at - 1])
        return delimiter
      end
      nil
    end

    # The column just *past* `delimiter`'s closer, searching from `from`,
    # or nil if this line does not contain one.
    #
    # Past rather than at, because every caller wants the end of the
    # token and a `Token`'s `end_col` is exclusive; returning the closer's
    # own column would put the same `+ close.size` at both call sites.
    #
    # `from` is what keeps a symmetric delimiter honest: `"""` opens and
    # closes with the same three characters, so a search starting at the
    # opener would find the opener. The caller passes the column after
    # it, which makes `""""""` an empty docstring rather than an
    # unterminated one.
    #
    # No escape handling, deliberately, and it is the same call
    # `#closing_quote` makes in the other direction. A backslash inside a
    # `/* */` does not escape the `*/`, and inside a `"""` block Python
    # says it does — honouring one and not the other needs to know which,
    # and getting it wrong in the permissive direction runs a string's
    # colour to the end of the block. Closing early leaves the tail
    # plain, which is the failure this module always chooses.
    private def self.closing_delimiter(line : String, from : Int32,
                                       delimiter : Delimiter) : Int32?
      i = from < 0 ? 0 : from
      last = line.size - delimiter.close.size
      while i <= last
        return i + delimiter.close.size if match_at?(line, i, delimiter.close)
        i += 1
      end
      nil
    end

    # Whether a comment marker starts at `at`.
    private def self.comment_at?(line : String, at : Int32, language : Language) : Bool
      language.line_comments.any? { |marker| match_at?(line, at, marker) }
    end

    # Whether `marker` sits at `at`. Compared character by character
    # rather than with `String#starts_with?`, which has no offset form --
    # and a `line[at..]` slice per character would allocate a string for
    # every column of every line of every fenced block on screen.
    #
    # `line[at + k]?` rather than an index, so a marker running off the
    # end of the line is false instead of an exception; that is what lets
    # the two callers scan to `line.size` without a bounds check of their
    # own.
    private def self.match_at?(line : String, at : Int32, marker : String) : Bool
      k = 0
      while k < marker.size && line[at + k]? == marker[k]
        k += 1
      end
      k == marker.size
    end

    private def self.keyword?(word : String, language : Language) : Bool
      return true if language.keywords.includes?(word)
      language.case_insensitive && language.keywords.includes?(word.downcase)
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
