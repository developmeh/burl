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
  # Since ticket #161 a fence is not the only block it decides:
  # CommonMark's other code block is four spaces of indent, and
  # `Result#indented_code` is that answer. It is the one construct here
  # whose *rule* needs to know what block encloses the line rather than
  # what the line says, so it is also the one with a stated limit —
  # `#indented_code?` colours the case it can prove and declines the
  # rest, which under-colours rather than contradicting the view next
  # door. `Container` is how much of "what encloses this line" the
  # module is willing to carry, and its comment argues the boundary.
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
  # bullet and a horizontal rule in the *same* constant
  # (`Palette::MARKER`, in burl's own `palette.cr`),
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
    #
    # `level` is a `:heading`'s 1-6 and 0 on every other kind. A fact
    # about the line rather than a styling decision: which levels are
    # drawn bold is the caller's rule (burl's is
    # `App::BOLD_HEADING_MAX_LEVEL`), and it can only apply one to the
    # editing view if the tokenizer says which heading this is.
    # Defaulted, so every other token is built exactly as before.
    record Token, start_col : Int32, end_col : Int32, kind : Symbol, level : Int32 = 0

    # What a container block above this line can still be doing to it
    # (ticket #161).
    #
    # A list item and a block quote are CommonMark's two *container*
    # blocks, and they are the reason four spaces of indent is not a
    # fact but a question: inside a container, indentation is measured
    # from the container's own content column, so `    text` under a
    # bullet is the item's hanging indent and ordinary prose, while the
    # same line at the top level is an indented code block.
    #
    # Three states rather than a `Bool` because the second half of the
    # question is what closed the container. A list survives a blank
    # line; what ends it is a non-blank line indented less than its
    # content column — *unless* that line is a lazy continuation of a
    # paragraph the item still has open, which looks identical. A blank
    # line closes any open paragraph, so a blank is exactly what makes
    # an unindented line below it provably not lazy, and `AfterBlank` is
    # that fact carried one line.
    #
    # **This is an over-approximation on purpose, and it is not the list
    # tracking ticket #161 refused.** It carries no marker column, no
    # content column and no nesting depth, so it can never say where a
    # container's indent baseline *is* — it only ever says that one may
    # be open, which makes `#tokenize` decline to read an indent as a
    # code block. Every imprecision in it therefore costs a colour and
    # can never invent one. Knowing the baseline is what a block parser
    # is for, and this module is defined by not being one.
    enum Container
      # Nothing above this line is an open list item or block quote, so
      # indentation means what it says.
      None

      # One may still be open, and the line above was not blank — so an
      # unindented line here could be a lazy continuation of a paragraph
      # inside it, and closes nothing.
      Open

      # One may still be open and the line above was blank. The blank
      # closed any paragraph it held, so the next unindented non-blank
      # line closes the container itself.
      AfterBlank
    end

    # `in_code_block`, `paragraph` and `container` are the state to
    # thread into the *next* line's call. A fenced block spans lines, so
    # a caller walking a document top-down carries the first along; a
    # caller colouring one line in isolation passes the defaults and
    # gets that line read as if it stood at the top of a document with
    # nothing open above it.
    #
    # `paragraph` says this line is paragraph text — which is the only
    # thing that makes the line *below* it ambiguous. `---` under a
    # paragraph is a setext h2 underline; anywhere else it is a thematic
    # break, and CommonMark says the underline wins when both readings
    # fit. See `#thematic_break` for what that costs and what it
    # deliberately does not attempt. Since ticket #161 it is read twice:
    # an indented code block may not interrupt a paragraph either, and
    # that is the same fact about the line above.
    #
    # `indented_code` is an answer about *this* line rather than state
    # for the next one, and is the one field here that is both: it says
    # the line is a four-space (or tab) indented code block, and a
    # caller that colours the inside of a fence with `#tokenize_code`
    # should give this line the same treatment (`BodyTokens.for_lines`
    # does). It is **not** folded into `in_code_block`, which stays the
    # fenced answer, because the two blocks begin and end on different
    # events: a fence's first and last lines are delimiters and the
    # block is what lies between them, while an indented block has no
    # delimiter at all — every line of it is content, and it ends
    # wherever the indent does. A caller that told them apart by
    # `in_code_block` alone would read a fence tag off a line of code
    # and treat the block's first line as a marker.
    record Result,
      tokens : Array(Token),
      in_code_block : Bool,
      paragraph : Bool = false,
      indented_code : Bool = false,
      container : Container = Container::None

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
    #
    # Ticket #161 was the next kind and went to `Result` by exactly that
    # test. An indented code block is *markdown*: it is decided by how
    # far a line is indented and by which container blocks are open
    # above it, both of which `#tokenize` can see and `#tokenize_code`
    # cannot — a language has no opinion about whether four spaces open
    # a block, and inside a fence the question does not arise at all,
    # because the fence already answered it.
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
    # indented code block instead.
    #
    # That last clause used to end "which is why a `    ---` is left
    # alone here" — the break rules could see that four spaces meant
    # something else without being able to say what, so they said
    # nothing. Ticket #161 gave the module the other half: where
    # `#indented_code?` can prove the block, `    ---` never reaches
    # these rules at all and is coloured as the code it is; where it
    # cannot — under a paragraph, or with a container open — the line
    # still falls through to here and is still left alone, for the
    # reason it always was.
    MIN_BREAK_RUN    = 3
    MAX_BLOCK_INDENT = 3

    def self.tokenize(line : String, in_code_block : Bool = false,
                      after_paragraph : Bool = false,
                      container : Container = Container::None) : Result
      tokens = [] of Token

      # An indented code block (ticket #161), and it is decided **before
      # the fence** on purpose. Four spaces beat three backticks in
      # CommonMark -- a `    ```crystal` standing at the top level after
      # a blank line is a code block containing the text "```crystal",
      # not a fence -- and getting that order wrong costs more than one
      # line's colour: `#fence?` would flip `in_code_block` on a fence
      # that never opened, and every line below it to the end of the
      # buffer would be coloured code until some other backtick run put
      # the state back. That ordering only covers the lines this branch
      # claims, and it declines under a paragraph; `#fence?` carries the
      # same limit itself for the rest (#264).
      #
      # `in_code_block` still wins over both, because inside a fence
      # nothing is markup at all.
      if !in_code_block && indented_code?(line, after_paragraph, container)
        tokens << Token.new(0, line.size, :code)
        return Result.new(tokens, false, indented_code: true, container: container)
      end

      # A fence line belongs to the block either way -- opening or
      # closing -- so it is coloured as code and flips the state for
      # whatever comes next. Up to three spaces of indent at the top
      # level, and any indent inside a container (see `#fence?`).
      if fence?(line, container)
        tokens << Token.new(0, line.size, :code) unless line.empty?
        return Result.new(tokens, !in_code_block, container: container_after(line, container))
      end

      # Inside a fence nothing else is markup: a `#` or a `*` in a code
      # block is code, and colouring it as a heading is exactly the
      # kind of wrong a line-at-a-time tokenizer is prone to if it
      # forgets its state.
      if in_code_block
        tokens << Token.new(0, line.size, :code) unless line.empty?
        return Result.new(tokens, true, container: container)
      end

      # Everything below this point is a markdown line, so this is where
      # the container state moves (ticket #161). The two branches above
      # deliberately carry theirs through untouched: their lines are not
      # markdown, and a `- item` inside a fenced block must not open a
      # list any more than it opens one in the reading view.
      #
      # Reassigned rather than kept beside the incoming value because
      # nothing below wants the incoming one: `#tokenize`'s answer is
      # always about the line *after* this one.
      container = container_after(line, container)

      # A thematic break, before the list marker below it: `- - -` opens
      # with exactly what a bullet does, and CommonMark resolves that
      # tie the same way round (a break wins over a list item).
      #
      # `after_paragraph` is the setext carve-out, and it is checked
      # first because CommonMark says the underline wins: `Foo` then
      # `---` is an h2, not a paragraph and a rule.
      if run = thematic_break(line)
        return Result.new(tokens, false, container: container) if after_paragraph && setext_underline?(line)
        tokens << Token.new(run[0], run[1], :marker)
        return Result.new(tokens, false, container: container)
      end

      # A setext underline that is *not* also a thematic break -- `===`,
      # or a `-` run shorter than `MIN_BREAK_RUN`. No token either way;
      # what this branch is for is `paragraph` going false, so that a
      # `---` on the line *after* an underline is read as the break it
      # is rather than as a second underline.
      return Result.new(tokens, false, container: container) if after_paragraph && setext_underline?(line)

      # The whole line, markers included -- a heading is a block, and
      # colouring only the `##` while its text stays prose-coloured
      # reads as a stray artefact rather than as a heading.
      #
      # From the indent rather than from column zero, which is
      # `#list_marker`'s reason repeated: a space has no ink, so a token
      # covering one only makes the run boundaries harder to reason
      # about. An unindented heading is `{0, line.size}` exactly as it
      # always was.
      if level = heading_level(line)
        tokens << Token.new(indent_of(line), line.size, :heading, level)
        return Result.new(tokens, false, container: container)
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
        return Result.new(tokens, false, container: container)
      end

      # The only line kind that leaves `paragraph` true, which is what
      # makes the setext check above narrow: everything with a block
      # marker of its own has already returned false. A blank line and a
      # block quote are the two that fall through to here and must not
      # -- `> quoted` then `---` is a quote and a rule in CommonMark,
      # not an h2, and `>` is the one block construct this module has no
      # other reason to know about.
      Result.new(inline_tokens(line), false, paragraph?(line), container: container)
    end

    # Whether a `---` on the *next* line would be this line's setext
    # underline rather than a rule of its own.
    private def self.paragraph?(line : String) : Bool
      return false if line.blank?
      return false if indent_of(line) > MAX_BLOCK_INDENT
      !block_quote?(line)
    end

    # A block quote's `>`, at an indent a block-level construct may
    # still start at.
    #
    # Split out of `#paragraph?` by ticket #161, which needed the same
    # fact for a different reason: a quote is a *container*, so the line
    # below it is measured from the quote's content column rather than
    # from the margin, and four spaces there is a lazy continuation
    # rather than a code block. `>` remains the one block construct this
    # module knows about without tokenizing — no `:marker` is emitted for
    # it, and nothing here colours a quote.
    private def self.block_quote?(line : String) : Bool
      indent = indent_of(line)
      indent <= MAX_BLOCK_INDENT && line[indent]? == '>'
    end

    # Whether this line is an indented code block (ticket #161).
    #
    # Three conditions, and the last one is the only one that looks at
    # the line itself.
    #
    # **It may not interrupt a paragraph.** That is CommonMark's rule
    # verbatim, and it is why `after_paragraph` is read here as well as
    # by the setext branch: `Foo` / `    bar` is one paragraph whose
    # second line happens to be indented, not a paragraph and a code
    # block. The ticket proposed "the previous line is blank", which is
    # the same rule seen from one side — a blank line is the commonest
    # thing that ends a paragraph, but a heading, a thematic break and a
    # closing fence end one too, and after all four CommonMark starts a
    # code block at four spaces. Reading the state that already exists
    # gets those three for free.
    #
    # **No container may be open**, which is the half a line-at-a-time
    # lexer cannot know exactly and this module deliberately only
    # over-approximates. See `Container`.
    #
    # **Four spaces or a tab**, which is `Reflow`'s test in burl's own
    # `reflow.cr` and is deliberately the same one: a tab is a four-
    # column stop in CommonMark, so a leading tab opens the block on its
    # own. The count is characters rather than expanded columns, so
    # `  <tab>x` — two spaces and a tab, four columns in a real parser —
    # is not recognised. That is an under-colour of a line nobody types
    # on purpose, and expanding tab stops properly would mean this
    # module disagreeing with `#indent_of`, which every other rule here
    # measures with.
    #
    # A blank line is never a code block even when it is all spaces:
    # CommonMark calls it blank, cmark folds it into whatever block
    # surrounds it, and a whole-line token on it would be a coloured
    # run of nothing.
    private def self.indented_code?(line : String, after_paragraph : Bool,
                                    container : Container) : Bool
      return false if after_paragraph
      return false unless container.none?
      return false if line.blank?
      line.starts_with?("    ") || line.starts_with?('\t')
    end

    # The `Container` state for the line *below* this one (ticket #161).
    #
    # Four rules, and every one of them errs towards `Open`:
    #
    # - A list marker or a `>` opens one. At any indent, because a
    #   nested item is indented by definition and this module cannot
    #   tell a nesting from a code block that happens to start with a
    #   bullet — the caller has already asked `#indented_code?` about
    #   that, and this is only reached when the answer was no.
    # - A blank line closes nothing. That is what a list *is* — a blank
    #   line between two items leaves the list open — and it is what
    #   makes the state worth having, since a `Bool` cleared on blank
    #   lines would be indistinguishable from no state at all.
    # - An unindented, non-blank line closes one, but only from
    #   `AfterBlank`. From `Open` the same line could be a lazy
    #   continuation of a paragraph still open inside the item, which is
    #   what hand-wrapping a long bullet at column zero produces, and
    #   closing on it would colour that item's next indented line as
    #   code while the reading view drew it as prose.
    # - An indented, non-blank line closes nothing: it is exactly what a
    #   container's content looks like. It also takes `AfterBlank` back
    #   to `Open`, because it may itself have opened a paragraph inside
    #   the item — which is what makes the *next* unindented line lazy
    #   again.
    private def self.container_after(line : String, container : Container) : Container
      return Container::Open if list_marker(line) || block_quote?(line)
      return container.none? ? Container::None : Container::AfterBlank if line.blank?
      return Container::None if container.none?
      return Container::None if container.after_blank? && indent_of(line) == 0
      Container::Open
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

    # C and C++, one profile. `//` comments, `/* */` blocks, `"` strings
    # and `'` character literals.
    #
    # **`#` is not a comment in C**, and that is the failure this entry
    # is here for: under `SHARED` every `#include`, `#define` and
    # `#ifdef` — the most visually prominent lines in a C file, and the
    # first ones in it — is grey from the hash to the end of the line.
    # The preprocessor words are keywords here for the same reason: a
    # run stops at the `#`, so what the scanner sees is `include`, and
    # the directive is the thing worth colouring on those lines.
    #
    # The type names (`int`, `char`, `void`, `size_t`'s friends are not
    # here but the built-ins are) are keywords in C in a way they are
    # not in the languages `KEYWORDS` was drawn from, where `string` and
    # `int` are ordinary identifiers. A named profile is allowed to be
    # precise about its own language; that is what naming it buys.
    #
    # **`new` and `delete` are deliberately absent** even though they
    # are C++ operators, and they are the entry in here that reads like
    # an oversight. C shares this profile, `new` is a perfectly ordinary
    # C variable name for the second half of a pair with `old`, and the
    # cost of the two directions is not symmetric: leaving them out
    # means two uncoloured operators in C++, putting them in means a
    # variable lighting up as a keyword in every C file that has one.
    C = Language.new("c", Set{
      "alignas", "alignof", "auto", "bool", "break", "case", "catch",
      "char", "class", "const", "constexpr", "continue", "default",
      "define", "do", "double", "elif", "else", "endif", "enum",
      "explicit", "extern", "false", "float", "for", "friend", "goto",
      "if", "ifdef", "ifndef", "include", "inline", "int", "long",
      "mutable", "namespace", "noexcept", "nullptr", "operator",
      "override", "pragma", "private", "protected", "public",
      "register", "restrict", "return", "short", "signed", "sizeof",
      "static", "struct", "switch", "template", "this", "throw", "true",
      "try", "typedef", "typename", "undef", "union", "unsigned",
      "using", "virtual", "void", "volatile", "while",
    }, ["//"], ['"', '\''], blocks: [BLOCK_COMMENT])

    # CSS. `/* */` and **nothing else**, which is the entry that earns
    # this profile more than any other in the table.
    #
    # `SHARED` gets CSS backwards twice on the same line. `#` opens a
    # comment there and in CSS it opens an id selector and every hex
    # colour, so `color: #fff;` loses everything from the hash onward to
    # comment grey — in a language where a hex colour is on a large
    # fraction of the lines. And `//` is a comment in `SHARED` and is
    # simply not a comment in CSS, so a `//` somebody pasted from Sass
    # greys a line the browser is going to execute. Both are the shape
    # of error this module cares most about: not a missing colour, but a
    # colour asserting something false.
    #
    # **Five keywords, and no property or value names.** `important`,
    # `inherit`, `initial`, `unset` and `revert` are the words that are
    # never anything else in a stylesheet. A list of properties would be
    # a list of English words — `font`, `color`, `content`, `order`,
    # `filter` — that appear as values, as parts of custom property
    # names and inside `calc()`, and colouring them would light up most
    # of the file. `@media` and friends are absent for a mechanical
    # reason on top of that: a word run stops at the `@`, so the entry
    # would have to be `media`, which is also a value.
    CSS = Language.new("css", Set{
      "important", "inherit", "initial", "revert", "unset",
    }, [] of String, ['"', '\''], blocks: [BLOCK_COMMENT])

    # Go. `//` comments, `/* */` blocks, `"` strings, `'` runes, and the
    # backtick raw string — which is a `blocks` entry because a raw
    # string is Go's here-doc and routinely spans lines.
    #
    # The failure without it is `SHARED`'s keyword set rather than its
    # comments: `end` is in there, and `start, end := 0, len(s)` is
    # about as ordinary as Go gets, so a Go block today has a variable
    # shouting in keyword blue while `chan`, `defer`, `range`, `select`
    # and `go` itself stay plain. `class`, `def`, `elsif`, `require` and
    # `then` are the same story with less traffic.
    #
    # `make`, `len`, `cap`, `append` and `error` are predeclared
    # identifiers rather than keywords, and are left out on the rule
    # `SHELL` states for `echo` and `cd`: they can be shadowed, they read
    # as ordinary calls, and colouring them would make the profile a
    # standard-library index instead of a grammar.
    GO = Language.new("go", Set{
      "break", "case", "chan", "const", "continue", "default", "defer",
      "else", "fallthrough", "false", "for", "func", "go", "goto", "if",
      "import", "interface", "iota", "map", "nil", "package", "range",
      "return", "select", "struct", "switch", "true", "type", "var",
    }, ["//"], ['"', '\''], blocks: [
      BLOCK_COMMENT,
      Delimiter.new("`", "`", :string),
    ])

    # Rust. `//` comments, `/* */` blocks, `"` strings — and **no `'`**,
    # which is Nix's lesson arriving in a second language.
    #
    # A Rust `'` is far more often a lifetime than a character literal:
    # `fn f<'a>(s: &'a str) -> &'a str` has three of them and no string
    # at all, and `SHARED` pairs the first with the second and colours
    # `'a>(s: &'` pink. `'static` alone on a line is the same bug with
    # one apostrophe. Char literals lose their colouring in exchange,
    # which is the under-colouring this module always prefers.
    #
    # **`#` is not a comment either**, and in Rust the hash is the
    # attribute sigil: `#[derive(Debug)]` and `#![allow(dead_code)]` sit
    # directly above the items they describe, so under `SHARED` the most
    # common non-code line in a Rust file reads as a comment.
    #
    # `/* */` nests in real Rust and does not here — the first `*/`
    # closes it. That is stated at `Delimiter` and repeated here because
    # Rust is the language where somebody will notice.
    RUST = Language.new("rust", Set{
      "as", "async", "await", "break", "const", "continue", "crate",
      "dyn", "else", "enum", "extern", "false", "fn", "for", "if",
      "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
      "ref", "return", "static", "struct", "super", "trait", "true",
      "type", "unsafe", "use", "where", "while",
    }, ["//"], ['"'], blocks: [BLOCK_COMMENT])

    # JavaScript and TypeScript, one profile. `//` comments, `/* */`
    # blocks, `"` and `'` strings, and the backtick template literal as
    # a block — a tagged template or a multi-line HTML fragment is the
    # normal way to write one.
    #
    # `#` is not a comment: a private class field is `this.#count`, so
    # `SHARED` greys the rest of every line that touches one. And JSDoc
    # is a `/** ... */` block, which means the documentation above every
    # exported function was the uncoloured half of the file.
    #
    # **The contextual keywords are left out**, and that is where this
    # entry does its thinking. `type`, `any`, `get`, `set`, `from`,
    # `of`, `as`, `declare` and `namespace` are all reserved in some
    # position and all ordinary identifiers in others — `const type =
    # req.query.type` is unremarkable code, and `get`/`set` are method
    # names before they are anything else. `of` and `as` are the two
    # kept, because `for (const x of xs)` and `x as T` are common enough
    # to be worth one rare false positive; the rest are not.
    JAVASCRIPT = Language.new("javascript", Set{
      "as", "async", "await", "break", "case", "catch", "class",
      "const", "continue", "debugger", "default", "delete", "do",
      "else", "enum", "export", "extends", "false", "finally", "for",
      "function", "if", "implements", "import", "in", "instanceof",
      "interface", "let", "new", "null", "of", "private", "protected",
      "public", "readonly", "return", "static", "super", "switch",
      "this", "throw", "true", "try", "typeof", "undefined", "var",
      "void", "while", "with", "yield",
    }, ["//"], ['"', '\''], blocks: [
      BLOCK_COMMENT,
      Delimiter.new("`", "`", :string),
    ])

    # Java. `//` comments, `/* */` blocks, `"` strings, `'` chars, and
    # the `"""` text block.
    #
    # Both blocks are the reason this entry exists rather than the
    # keywords, which `SHARED` mostly already had. Javadoc is a
    # `/** ... */` above every public member, so in a language whose
    # convention is that every API is documented, the documentation was
    # the part with no colour. Text blocks are Java's answer to the
    # heredoc and hold the SQL and JSON people actually paste.
    #
    # `var`, `record`, `sealed` and `yield` are contextual keywords and
    # are left out: all four are legal identifiers, `var` and `record`
    # are common ones, and the rule this table follows is that a word
    # earns keyword colour by being a keyword wherever it appears.
    JAVA = Language.new("java", Set{
      "abstract", "assert", "boolean", "break", "byte", "case", "catch",
      "char", "class", "const", "continue", "default", "do", "double",
      "else", "enum", "extends", "false", "final", "finally", "float",
      "for", "goto", "if", "implements", "import", "instanceof", "int",
      "interface", "long", "native", "new", "null", "package",
      "private", "protected", "public", "return", "short", "static",
      "strictfp", "super", "switch", "synchronized", "this", "throw",
      "throws", "transient", "true", "try", "void", "volatile", "while",
    }, ["//"], ['"', '\''], blocks: [
      BLOCK_COMMENT,
      Delimiter.new("\"\"\"", "\"\"\"", :string),
    ])

    # HTML, and XML and SVG with it. `<!-- -->` blocks, `"` and `'`
    # attribute quotes, **no line comments and no keywords at all**.
    #
    # The empty keyword set is the honest answer rather than a gap. A
    # markup language has no identifiers that are reserved words; what
    # it has is tags and attributes, and `SHARED` colouring `class` in
    # `<label for="x" class="y">` is not it recognising HTML, it is a
    # Java keyword happening to be spelled the same. Strings and
    # comments are what there is to say here, so they are what this
    # profile says.
    #
    # `//` had to go for a reason that shows up in prose rather than in
    # markup: an unquoted `http://example.com` in the page's text greys
    # everything after it. `#` had to go for the same reason a CSS
    # colour did.
    #
    # XML and SVG map here rather than to a profile of their own because
    # this profile is exactly the three rules all of them share, and a
    # second copy of it would be three constants to keep in step for no
    # difference on screen.
    HTML = Language.new("html", Set(String).new, [] of String, ['"', '\''],
      blocks: [Delimiter.new("<!--", "-->", :comment)])

    # Tag or extension to profile. Both spellings of each language, since
    # the same table answers a fence's info string (```` ```crystal ````)
    # and a code note's extension (`.cr`) — they are one question asked by
    # two callers, and a note whose extension is `.cr` and a block tagged
    # `crystal` had better look the same.
    #
    # **Twelve languages, and it used to be five.** The note here argued
    # the shortness was the design: the first four are what this
    # repository is written in, which is the only set whose keywords
    # anybody here can check against real files rather than against
    # memory, and Python was the fifth because it is the language a
    # person is most likely to paste. Everything else fell to `SHARED`,
    # so the table could grow one verified language at a time instead of
    # arriving as a wall of half-remembered grammars.
    #
    # That is still the rule the seven additions were held to, and each
    # of them names the thing that is *wrong* today rather than a
    # grammar it would like to have (ticket #165): `#include` read as a
    # comment in C, `#fff` read as a comment in CSS, `end` read as a
    # keyword in Go, `'a` read as a string in Rust, `this.#count` read
    # as a comment in JavaScript, an undocumented-looking Javadoc in
    # Java, `http://` read as a comment in an HTML page's prose. Every
    # one of those is `SHARED` asserting something false, which is a
    # worse failure than the missing colour a new profile also happens
    # to fix.
    #
    # **What is deliberately still absent is as much of the argument as
    # what is here.** JSON, YAML and TOML are the obvious next names and
    # none of them earns an entry: `#` really is YAML's and TOML's
    # comment, `"` and `'` really are their strings, `true`/`false`/
    # `null` are already in `KEYWORDS`, and JSON has no comment at all
    # to get wrong. A profile that changes nothing on screen is a
    # constant to keep current in exchange for no colour. Ruby is absent
    # for a narrower reason: what it would add over `SHARED` is
    # `=begin`/`=end`, and those are only comments at column zero, which
    # is an anchoring rule `Delimiter` cannot express and should not
    # learn for one language.
    LANGUAGES = {
      "cr"         => CRYSTAL,
      "crystal"    => CRYSTAL,
      "py"         => PYTHON,
      "python"     => PYTHON,
      "sql"        => SQL,
      "nix"        => NIX,
      "sh"         => SHELL,
      "bash"       => SHELL,
      "zsh"        => SHELL,
      "shell"      => SHELL,
      "c"          => C,
      "h"          => C,
      "cc"         => C,
      "cpp"        => C,
      "cxx"        => C,
      "hpp"        => C,
      "c++"        => C,
      "css"        => CSS,
      "go"         => GO,
      "rs"         => RUST,
      "rust"       => RUST,
      "js"         => JAVASCRIPT,
      "jsx"        => JAVASCRIPT,
      "mjs"        => JAVASCRIPT,
      "cjs"        => JAVASCRIPT,
      "javascript" => JAVASCRIPT,
      "ts"         => JAVASCRIPT,
      "tsx"        => JAVASCRIPT,
      "typescript" => JAVASCRIPT,
      "java"       => JAVA,
      "html"       => HTML,
      "htm"        => HTML,
      "xml"        => HTML,
      "svg"        => HTML,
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

    # A fence delimiter, opening or closing.
    #
    # **At most `MAX_BLOCK_INDENT` spaces in, when no container is open**
    # (#264), which is CommonMark's rule for an opening and a closing
    # fence alike. Without it, `Foo` / `    ```crystal` opened a fence
    # that cmark never opens -- a fence may interrupt a paragraph, but
    # not from four spaces in, so the line is a lazy continuation --
    # and every line below it was coloured code to the end of the note.
    # `#indented_code?` claims four spaces first at the top level and
    # was the only guard, and it declines under a paragraph by design.
    #
    # **Inside a container the limit is not applied, on purpose.** There
    # CommonMark measures the indent from the list item's content
    # column, not from the margin, and `Container` records only that a
    # container may be open, never where its content starts (see its
    # comment). A list item's fence at four spaces is a real fence --
    # cmark reads `- step one` / `    ```sh` as a code block in the item
    # -- and a limit applied here would colour every list-nested block
    # as prose while the reading view drew code. Paul chose this
    # trade-off on 2026-09-24 over applying the limit everywhere.
    #
    # **What that leaves wrong**: a lone ``` indented four or more
    # columns past a list item's content column is indented code to
    # cmark, and here it still opens a fence. If nothing closes it, the
    # rest of the note is coloured code. Only knowing the content column
    # would fix it, and that is the block parser this module is defined
    # by not being.
    private def self.fence?(line : String, container : Container = Container::None) : Bool
      return false if container.none? && indent_of(line) > MAX_BLOCK_INDENT
      line.lstrip.starts_with?("```")
    end

    # `#` through `######` followed by a space or by the end of the line
    # (#264: cmark draws a bare `#` as an empty h1). The space is
    # required when anything follows, so `#hashtag` stays prose --
    # CommonMark says the same, and it is the difference between
    # colouring a heading and colouring every tag someone writes
    # mid-sentence.
    #
    # **The scan starts at `#indent_of`, not at column zero** (ticket
    # #257). Up to `MAX_BLOCK_INDENT` spaces before a block marker is
    # CommonMark's rule for the whole family, and every other member of
    # it here already honoured that -- `#thematic_break`,
    # `#setext_underline?`, `#paragraph?`, `#block_quote?`. Headings
    # were the one the rule was never applied to, which nobody could
    # see until #187 put a Tab key in the body and made an indented
    # line something a person produces on purpose. The cost of missing
    # it is the specific failure this module exists to prevent: cmark
    # drew `   # Foo` as a heading, the editing pane drew it as prose,
    # and the two views of one note disagreed about what the line *is*.
    #
    # Four spaces is not this branch's to reject politely -- it is an
    # indented code block, `#indented_code?` has already claimed it
    # above, and the guard here is what keeps that true on the paths
    # where it hasn't (inside a container, or interrupting a paragraph,
    # where four spaces is a continuation and still not a heading).
    #
    # A leading *tab* counts as one column here rather than four,
    # `#indent_of`'s measure and therefore the whole module's. See
    # `#indented_code?` for why that under-approximation is deliberate:
    # it catches a leading tab on its own line before this is reached,
    # and expanding stops properly would put this rule at odds with
    # every other one.
    private def self.heading_level(line : String) : Int32?
      start = indent_of(line)
      return nil if start > MAX_BLOCK_INDENT
      hashes = 0
      while start + hashes < line.size && line[start + hashes] == '#'
        hashes += 1
      end
      return nil if hashes == 0 || hashes > MAX_HEADING_LEVEL
      return hashes if start + hashes == line.size
      return nil unless line[start + hashes] == ' '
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
