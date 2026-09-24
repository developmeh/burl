require "./spec_helper"

private alias Token = RaylibWidgets::SyntaxHighlighter::Token

private alias Container = RaylibWidgets::SyntaxHighlighter::Container

private def tokenize(line : String, in_code_block : Bool = false,
                     after_paragraph : Bool = false,
                     container : Container = Container::None)
  RaylibWidgets::SyntaxHighlighter.tokenize(line, in_code_block, after_paragraph, container)
end

# `{start_col, end_col, kind}` triples, which is what almost every
# assertion below is really about -- boundaries, not object identity.
private def spans(line : String, in_code_block : Bool = false)
  tokenize(line, in_code_block).tokens.map { |t| {t.start_col, t.end_col, t.kind} }
end

# The same triples for a line standing directly under paragraph text --
# the one piece of context that changes how `---` reads (ticket #157).
private def para_spans(line : String)
  tokenize(line, false, true).tokens.map { |t| {t.start_col, t.end_col, t.kind} }
end

# The same triples for a line standing inside a list item or a block
# quote (ticket #161) -- the context that stops an indent being read as
# a code block, because inside a container it is the container's own.
private def container_spans(line : String, container : Container = Container::Open)
  tokenize(line, false, false, container).tokens.map { |t| {t.start_col, t.end_col, t.kind} }
end

# The same triples, for `.tokenize_code` on a line that opens inside no
# block -- which is every example that predates ticket #165, and the
# only way a caller colouring one line in isolation can call it.
private def code_spans(line : String)
  RaylibWidgets::SyntaxHighlighter.tokenize_code(line)
    .tokens.map { |t| {t.start_col, t.end_col, t.kind} }
end

# The same, under a named language profile (ticket #160). Takes the tag
# rather than the `Language` so an example reads the way a caller does:
# a caller has a fence's info string or a note's extension, never a
# profile object.
private def code_spans(line : String, tag : String?)
  language = RaylibWidgets::SyntaxHighlighter.language(tag)
  RaylibWidgets::SyntaxHighlighter.tokenize_code(line, language)
    .tokens.map { |t| {t.start_col, t.end_col, t.kind} }
end

# A whole block, walked the way a caller does (ticket #165): one
# `CodeResult` per line, each one's `open` threaded into the next. The
# answer is one array of triples per line, so an example can assert
# where a `/* */` starts and where it stops in the same breath.
private def code_block_spans(lines : Array(String), tag : String?)
  language = RaylibWidgets::SyntaxHighlighter.language(tag)
  open = nil.as(RaylibWidgets::SyntaxHighlighter::Delimiter?)
  lines.map do |line|
    result = RaylibWidgets::SyntaxHighlighter.tokenize_code(line, language, open)
    open = result.open
    result.tokens.map { |t| {t.start_col, t.end_col, t.kind} }
  end
end

# A whole markdown document, walked the way `BodyTokens.for_lines` has
# to (ticket #161): all three of `#tokenize`'s state fields threaded
# into the next line's call, since an indented code block is decided by
# two of them at once. The `Result`s come back whole so an example can
# ask for kinds or for `indented_code` without a second walker.
private def walk(doc : Array(String))
  in_code_block = false
  after_paragraph = false
  container = Container::None
  doc.map do |line|
    result = tokenize(line, in_code_block, after_paragraph, container)
    in_code_block = result.in_code_block
    after_paragraph = result.paragraph
    container = result.container
    result
  end
end

# The kinds each line of a walked document came back with.
private def walk_kinds(doc : Array(String))
  walk(doc).map { |result| result.tokens.map(&.kind) }
end

# What is still open at the end of a walked block -- nil when it closed.
private def code_block_open(lines : Array(String), tag : String?)
  language = RaylibWidgets::SyntaxHighlighter.language(tag)
  open = nil.as(RaylibWidgets::SyntaxHighlighter::Delimiter?)
  lines.each do |line|
    open = RaylibWidgets::SyntaxHighlighter.tokenize_code(line, language, open).open
  end
  open
end

describe RaylibWidgets::SyntaxHighlighter do
  it "returns no tokens for ordinary prose" do
    spans("just some plain text").should be_empty
  end

  it "returns no tokens for an empty line" do
    result = tokenize("")
    result.tokens.should be_empty
    result.in_code_block.should be_false
  end

  describe "headings" do
    it "reports the heading's level on its token, and 0 on every other kind" do
      # burl draws h1-h2 bold and h3 and below regular (2026-09-24), in
      # the editing view as in the reading one, and the editing view can
      # only do that if the token says which level it is. Every level,
      # so a level read off the wrong column or clamped would show.
      (1..6).each do |level|
        tokenize("#{"#" * level} Title").tokens.map(&.level).should eq([level])
      end
      tokenize("  ### Indented").tokens.map(&.level).should eq([3])
      tokenize("**bold** and `code`").tokens.map(&.level).uniq.should eq([0])
    end

    it "tokenizes the whole heading line, markers included" do
      spans("# Title").should eq([{0, 7, :heading}])
    end

    it "accepts every level from one to six hashes" do
      (1..6).each do |level|
        line = "#{"#" * level} Title"
        spans(line).should eq([{0, line.size, :heading}])
      end
    end

    it "rejects a seventh hash -- that is literal text in CommonMark" do
      spans("####### Title").should be_empty
    end

    it "requires the space after the hashes, so #hashtag stays prose" do
      spans("#hashtag").should be_empty
    end

    it "does not treat a hash mid-line as a heading" do
      spans("not a # heading").should be_empty
    end

    it "swallows inline markup inside the heading rather than nesting it" do
      # One `:heading` token spanning the line, not heading + emphasis:
      # tokens are non-overlapping by contract.
      spans("# a **bold** title").should eq([{0, 18, :heading}])
    end

    # Ticket #257. Up to three leading spaces is a heading in
    # CommonMark and four is an indented code block, and this module
    # knew that for every other block marker before it knew it for this
    # one -- so an indented heading drew as prose in the editing pane
    # while cmark drew it as a heading in the reading one. #187's Tab is
    # what made anyone type one on purpose.
    it "reads a heading indented by up to three spaces" do
      (1..3).each do |indent|
        line = "#{" " * indent}# Title"
        spans(line).should eq([{indent, line.size, :heading}])
      end
    end

    it "starts the token at the indent, not at the margin" do
      # The leading whitespace is not part of the token, for
      # `#list_marker`'s stated reason: a space has no ink, so a token
      # covering one only makes the run boundaries harder to reason
      # about. Column 0 is still column 0 for an unindented heading.
      spans("# Title").should eq([{0, 7, :heading}])
      spans("  ## Deeper").should eq([{2, 11, :heading}])
    end

    it "leaves four spaces to the code block, which is CommonMark's rule" do
      # Not a heading by any of the three routes this line can arrive
      # on. At the top level `#indented_code?` claims it first; under a
      # paragraph and inside a container it claims nothing, and the
      # heading rule has to refuse on its own -- otherwise four spaces
      # would mean code in one context and a heading in the other two.
      spans("    # not a heading").should eq([{0, 19, :code}])
      para_spans("    # not a heading").should be_empty
      container_spans("    # not a heading").should be_empty
    end

    it "still refuses an indented #hashtag" do
      # The space after the hashes is required at every indent: the
      # scan moved, the rule did not.
      spans("   #hashtag").should be_empty
    end

    it "reads hashes alone on a line as an empty heading (#264)" do
      # CommonMark's opening sequence is followed by a space *or the end
      # of the line*, and cmark draws `#` and `###` as empty h1 and h3.
      # The #hashtag rule is untouched: there a character follows.
      spans("#").should eq([{0, 1, :heading}])
      spans("###").should eq([{0, 3, :heading}])
      spans("  ##").should eq([{2, 4, :heading}])
      spans("#######").should be_empty
    end
  end

  describe "emphasis" do
    # Ticket #155: `**strong**` and `*emphasis*` are two kinds, not one.
    # A renderer draws the first in a bold face and the second only in a
    # colour, so a source view that could not tell them apart could not
    # agree with it -- which is the whole of what these two describes
    # are pinning.
    it "tokenizes **bold** as :strong including both pairs of markers" do
      spans("**bold**").should eq([{0, 8, :strong}])
    end

    it "tokenizes __bold__ as :strong too" do
      # Both spellings, one kind. This one is also a fix: the single-`_`
      # rule used to match first and return the *inner* pair, {1, 7}.
      spans("__bold__").should eq([{0, 8, :strong}])
    end

    it "tokenizes *italic* as :emphasis including both markers" do
      spans("*italic*").should eq([{0, 8, :emphasis}])
    end

    it "tokenizes _underscore italic_ as :emphasis" do
      spans("_it_").should eq([{0, 4, :emphasis}])
    end

    it "keeps the two kinds apart on one line" do
      # "**a** and *b*": strong 0-5, emphasis 10-13. The single line
      # that would have been impossible to write before #155.
      spans("**a** and *b*").should eq([{0, 5, :strong}, {10, 13, :emphasis}])
    end

    it "finds emphasis mid-line at the right columns" do
      # "say **hi** now" -- the run starts at column 4 and ends at 10.
      spans("say **hi** now").should eq([{4, 10, :strong}])
    end

    it "finds two emphasis runs on one line without overlapping them" do
      # "*a* and *b*": 0-3 and 8-11.
      spans("*a* and *b*").should eq([{0, 3, :emphasis}, {8, 11, :emphasis}])
    end

    it "ignores an unclosed marker -- half-typed markup is not markup yet" do
      spans("**bold").should be_empty
      spans("*italic").should be_empty
      spans("_it").should be_empty
      spans("__bold").should be_empty
    end

    it "ignores an empty marker pair, which has no text to emphasise" do
      spans("a ** b").should be_empty
      spans("a __ b").should be_empty
    end

    it "prefers bold over italic when both readings are possible" do
      # "**x**" must be one 0-5 token, not "*" + "*x*" + "*".
      spans("**x**").should eq([{0, 5, :strong}])
      spans("__x__").should eq([{0, 5, :strong}])
    end
  end

  describe "list markers" do
    it "tokenizes a bullet and leaves the item's text as prose" do
      # Only the `-`. The item's words are ordinary text, exactly as a
      # rendered view draws them -- the marker is the only coloured run.
      spans("- item").should eq([{0, 1, :marker}])
      spans("* item").should eq([{0, 1, :marker}])
      spans("+ item").should eq([{0, 1, :marker}])
    end

    it "tokenizes an ordered marker with its punctuation" do
      spans("1. item").should eq([{0, 2, :marker}])
      spans("42) item").should eq([{0, 3, :marker}])
    end

    it "finds a marker at any indent, which is what nesting looks like" do
      # With a list open above it, which is the only way a line can be
      # nested inside one (ticket #161). The identical line with nothing
      # open above it is an indented code block in CommonMark, and is
      # coloured as one -- see "indented code blocks" below.
      container_spans("    - nested").should eq([{4, 5, :marker}])
    end

    it "requires the space, so -x and 3.14 stay prose" do
      spans("-x").should be_empty
      spans("3.14 is pi").should be_empty
    end

    it "does not make a thematic break into a bullet" do
      # `---` used to be asserted here as prose, on the grounds that
      # requiring the space after a bullet is what keeps it out of the
      # list rules. It still is; what changed with ticket #157 is that
      # it now has a rule of its own below, and `- - -` -- which does
      # have the space -- is a break rather than a bullet followed by
      # two dashes.
      spans("---").should eq([{0, 3, :marker}])
      spans("- - -").should eq([{0, 5, :marker}])
    end

    it "rejects an implausibly long ordered marker" do
      # CommonMark's nine-digit limit: a pasted figure is not a list.
      spans("1234567890. not a list").should be_empty
    end

    it "does not claim a bullet as half an emphasis run" do
      # The reason the inline scan starts past the marker: `*` opens
      # both constructs, and this line has one of each.
      spans("* an *aside* here").should eq([{0, 1, :marker}, {5, 12, :emphasis}])
    end

    it "still finds markup in the item's own text" do
      spans("- a **strong** item").should eq([{0, 1, :marker}, {4, 14, :strong}])
    end

    it "does not treat a bullet inside a fenced block as a marker" do
      spans("- item", in_code_block: true).should eq([{0, 6, :code}])
    end
  end

  describe "inline code spans" do
    it "tokenizes a `code` span including the backticks" do
      spans("a `code` b").should eq([{2, 8, :code}])
    end

    it "wins over emphasis inside it, rather than splitting the span" do
      spans("`**not bold**`").should eq([{0, 14, :code}])
    end

    it "ignores an unclosed backtick" do
      spans("a `code").should be_empty
    end

    it "handles two spans on one line" do
      spans("`a` and `b`").should eq([{0, 3, :code}, {8, 11, :code}])
    end
  end

  describe "fenced code blocks" do
    it "reports the fence line as code and flips the state on" do
      result = tokenize("```")
      result.tokens.should eq([Token.new(0, 3, :code)])
      result.in_code_block.should be_true
    end

    it "treats an info string on the fence as part of the fence line" do
      result = tokenize("```crystal")
      result.tokens.should eq([Token.new(0, 10, :code)])
      result.in_code_block.should be_true
    end

    it "recognises an indented fence" do
      tokenize("  ```").in_code_block.should be_true
    end

    it "flips the state back off on the closing fence" do
      tokenize("```", in_code_block: true).in_code_block.should be_false
    end

    it "does not open a fence indented four spaces under a paragraph (#264)" do
      # `#indented_code?` claims four spaces first at the top level, but
      # it declines under a paragraph (indented code may not interrupt
      # one), and then nothing else guarded the indent. cmark reads
      # `Foo` / `    ```crystal` / `bar baz` as ONE paragraph: a fence
      # may interrupt a paragraph but not from four spaces in, so the
      # line is a lazy continuation. Opening a fence here coloured every
      # line below it as code, to the end of the note.
      tokenize("    ```crystal", after_paragraph: true).in_code_block.should be_false
      tokenize("   ```crystal", after_paragraph: true).in_code_block.should be_true
    end

    it "does not close a fence on a delimiter indented four spaces (#264)" do
      # The same limit on the other end, and cmark agrees: `    ```` is
      # content of the block, since a closing fence may be indented at
      # most three spaces, and the block is still open below it.
      tokenize("    ```", in_code_block: true).in_code_block.should be_true
      tokenize("   ```", in_code_block: true).in_code_block.should be_false
    end

    it "still opens and closes a fence indented four spaces inside a list item (#264)" do
      # The limit above is CommonMark's for the top level, and inside a
      # container the indent is measured from the item's own content
      # column, which this module does not track. cmark reads
      # `- step one` / `    ```sh` / `    make` / `    ```` as a fenced
      # block inside the item, so a container open above the line keeps
      # the old reading: a fence at any indent. Applying the limit here
      # would colour every list-nested block as prose while the reading
      # view drew code.
      [Container::Open, Container::AfterBlank].each do |container|
        tokenize("    ```sh", container: container).in_code_block.should be_true
        tokenize("    ```", in_code_block: true, container: container).in_code_block.should be_false
      end
    end

    it "tags a whole line inside the block as code" do
      result = tokenize("x = 1", in_code_block: true)
      result.tokens.should eq([Token.new(0, 5, :code)])
      result.in_code_block.should be_true
    end

    it "does not colour markup inside the block as markup" do
      # The single most valuable thing the state parameter buys: a `#`
      # in a code block is a comment, not a heading.
      spans("# not a heading", in_code_block: true).should eq([{0, 15, :code}])
      spans("**not bold**", in_code_block: true).should eq([{0, 12, :code}])
    end

    it "emits no token for a blank line inside the block" do
      result = tokenize("", in_code_block: true)
      result.tokens.should be_empty
      result.in_code_block.should be_true
    end

    it "carries the state across a whole document, line by line" do
      # The case a per-line signature exists for: a fence opens, the
      # lines between are code regardless of what they contain, and a
      # matching fence closes it, after which prose is prose again.
      doc = [
        "# Real heading",
        "```",
        "# not a heading",
        "**not bold**",
        "```",
        "# Real heading again",
      ]
      state = false
      kinds = doc.map do |line|
        result = tokenize(line, state)
        state = result.in_code_block
        result.tokens.map(&.kind)
      end
      kinds.should eq([[:heading], [:code], [:code], [:code], [:code], [:heading]])
      state.should be_false
    end
  end

  # Ticket #157's second half. The colour is the easy part -- `:marker`
  # is the kind burl's rendered view already draws a rule in -- and the
  # whole of the work is the one line a line-at-a-time lexer cannot read
  # on its own: `---` under a paragraph is an h2 underline.
  describe "thematic breaks" do
    it "takes a run of -, _ or * as one whole-line marker" do
      spans("---").should eq([{0, 3, :marker}])
      spans("***").should eq([{0, 3, :marker}])
      spans("___").should eq([{0, 3, :marker}])
      spans("-----").should eq([{0, 5, :marker}])
    end

    it "allows spaces between the characters, which is what makes - - - not a bullet" do
      spans("- - -").should eq([{0, 5, :marker}])
      spans("* * *").should eq([{0, 5, :marker}])
    end

    it "excludes trailing whitespace from the run" do
      # A space has no ink, exactly as for a list marker.
      spans("---   ").should eq([{0, 3, :marker}])
    end

    it "requires three, so -- is prose" do
      spans("--").should be_empty
      spans("**").should be_empty
    end

    it "rejects a line with anything else on it" do
      spans("--- and text").should be_empty
      spans("|---|---|").should be_empty
    end

    it "allows up to three spaces of indent and no more" do
      spans("   ---").should eq([{3, 6, :marker}])
      # Four spaces is an indented code block in CommonMark. This
      # assertion used to be `should be_empty` -- the rule could see
      # that the line was not a break without being able to say what it
      # was, so it said nothing. Ticket #161 is the other half: with
      # nothing open above, the line is the code block it really is.
      spans("    ---").should eq([{0, 7, :code}])
      # And where the block cannot be proved, the old answer stands:
      # under a paragraph the line is a lazy continuation, and inside a
      # container the indent is the container's.
      para_spans("    ---").should be_empty
      container_spans("    ---").should be_empty
    end

    it "is not a break inside a fenced block" do
      spans("---", in_code_block: true).should eq([{0, 3, :code}])
    end

    describe "the setext ambiguity" do
      it "leaves a tight - run alone when it underlines a paragraph" do
        # `Foo` / `---` is an h2 in CommonMark, and the rendered view
        # draws it as one. Colouring the underline as a rule here would
        # be this view asserting something the other one contradicts.
        tokenize("---", after_paragraph: true).tokens.should be_empty
        tokenize("-", after_paragraph: true).tokens.should be_empty
      end

      it "still marks the forms that cannot be an underline" do
        # A setext underline is one unbroken run of `-`; everything else
        # is unambiguous wherever it appears, paragraph above or not.
        para_spans("***").should eq([{0, 3, :marker}])
        para_spans("___").should eq([{0, 3, :marker}])
        para_spans("- - -").should eq([{0, 5, :marker}])
      end

      it "reports which lines a following --- would underline" do
        tokenize("Just some prose").paragraph.should be_true
        tokenize("").paragraph.should be_false
        tokenize("   ").paragraph.should be_false
        tokenize("# A heading").paragraph.should be_false
        tokenize("- an item").paragraph.should be_false
        tokenize("> quoted").paragraph.should be_false
        tokenize("```").paragraph.should be_false
        tokenize("x = 1", in_code_block: true).paragraph.should be_false
        tokenize("---").paragraph.should be_false
      end

      it "does not let an underline underline a second time" do
        # `Foo` / `===` / `---`: the first underline closes the
        # paragraph, so the `---` below it is the rule it really is.
        tokenize("===", after_paragraph: true).paragraph.should be_false
      end

      it "walks a document the way a caller has to" do
        doc = [
          "Setext title",
          "---",
          "",
          "---",
          "# ATX title",
          "---",
        ]
        code_state = false
        para_state = false
        kinds = doc.map do |line|
          result = tokenize(line, code_state, para_state)
          code_state = result.in_code_block
          para_state = result.paragraph
          result.tokens.map(&.kind)
        end
        # Line 2 underlines the title and is silent; line 4 stands after
        # a blank and line 6 after a heading, and both are rules.
        kinds.should eq([[] of Symbol, [] of Symbol, [] of Symbol, [:marker], [:heading], [:marker]])
      end
    end
  end

  # Ticket #161. CommonMark's other code block, and the first construct
  # here whose rule is about what *encloses* the line rather than what
  # the line says -- so the examples come in pairs: the case the lexer
  # can prove, and the identical line in a context where it cannot and
  # deliberately says nothing.
  describe "indented code blocks" do
    it "colours four spaces standing at the top level" do
      spans("    def greet").should eq([{0, 13, :code}])
    end

    it "takes a tab as the same four columns" do
      spans("\tdef greet").should eq([{0, 10, :code}])
    end

    it "reports the block so a caller can colour its contents" do
      # The field, not just the token: burl's editor hands these lines
      # to `#tokenize_code` exactly as it hands it the lines inside a
      # fence, and the whole-line `:code` token is only what a caller
      # with nothing better to do with them gets.
      tokenize("    def greet").indented_code.should be_true
      tokenize("ordinary prose").indented_code.should be_false
      tokenize("x = 1", in_code_block: true).indented_code.should be_false
    end

    it "will not interrupt a paragraph" do
      # `Foo` / `    bar` is one paragraph with a hand-indented second
      # line, which is what CommonMark says and what the reading view
      # draws.
      para_spans("    def greet").should be_empty
    end

    it "will not read an indent that belongs to a container" do
      # Inside a list item four spaces is the item's own hanging indent,
      # and inside a quote it is a lazy continuation. Neither is a block
      # this module can measure, so neither gets a colour.
      container_spans("    def greet").should be_empty
      container_spans("    def greet", Container::AfterBlank).should be_empty
    end

    it "reads everything in the block as code and nothing as markup" do
      # The reason this branch runs before the heading, break and list
      # rules: inside the block all three are literal text, and the
      # reading view draws them as such.
      spans("    # not a heading").should eq([{0, 19, :code}])
      spans("    - not a bullet").should eq([{0, 18, :code}])
      spans("    ---").should eq([{0, 7, :code}])
    end

    it "beats a fence, and does not leave a fence open behind it" do
      # Four spaces win over three backticks in CommonMark, and getting
      # that order wrong would cost far more than this line's colour:
      # `#fence?` would flip `in_code_block` on a fence that never
      # opened and colour the rest of the buffer as its contents.
      result = tokenize("    ```crystal")
      result.tokens.map(&.kind).should eq([:code])
      result.in_code_block.should be_false
      result.indented_code.should be_true
    end

    it "is not consulted inside a fence, where the fence has already answered" do
      result = tokenize("    indented", in_code_block: true)
      result.in_code_block.should be_true
      result.indented_code.should be_false
    end

    it "is never a blank line, however many spaces it has" do
      spans("      ").should be_empty
      tokenize("      ").indented_code.should be_false
    end

    it "runs on, and re-opens after a blank line inside it" do
      # Threading `paragraph` is what continues the block: a code line
      # is not paragraph text, so the line below it may be indented too.
      # A blank line ends it here and cmark keeps it inside the block --
      # a difference with nothing to show for it, since the next
      # indented line opens a block again and a blank line has no ink.
      walk_kinds([
        "    one",
        "    two",
        "",
        "    three",
        "after",
      ]).should eq([[:code], [:code], [] of Symbol, [:code], [] of Symbol])
    end

    it "opens after every block a paragraph is not" do
      # A heading, a rule and a closing fence all end a paragraph, and
      # CommonMark starts a code block at four spaces after each -- no
      # blank line required, which is why the rule reads `paragraph`
      # rather than "the line above was blank".
      walk_kinds([
        "# Title",
        "    code",
        "---",
        "    code",
        "```",
        "fenced",
        "```",
        "    code",
      ]).should eq([
        [:heading], [:code], [:marker], [:code],
        [:code], [:code], [:code], [:code],
      ])
    end

    describe "the container ambiguity" do
      it "stays quiet under a list, blank line or not" do
        # The list is still open across the blank, so both indented
        # lines are the item's own text in the reading view.
        walk_kinds([
          "- item",
          "    still the item",
          "",
          "    still the item",
        ]).should eq([[:marker], [] of Symbol, [] of Symbol, [] of Symbol])
      end

      it "opens again once an unindented line has closed the list" do
        walk_kinds([
          "- item",
          "",
          "prose closes the list",
          "",
          "    code",
        ]).should eq([[:marker], [] of Symbol, [] of Symbol, [] of Symbol, [:code]])
      end

      it "does not let a lazy continuation close the list" do
        # `- item` / `wrapped` is one item in CommonMark: an unindented
        # line directly under an open paragraph continues it rather than
        # closing anything. Reading that as the end of the list would
        # colour the last line as code while the reading view drew it as
        # the item's prose -- the one direction this module refuses.
        walk_kinds([
          "- item",
          "wrapped by hand at column zero",
          "",
          "    still the item",
        ]).should eq([[:marker], [] of Symbol, [] of Symbol, [] of Symbol])
      end

      it "stays quiet under a block quote" do
        walk_kinds([
          "> quoted",
          "    lazy continuation of the quote",
        ]).should eq([[] of Symbol, [] of Symbol])
      end

      it "reports the container state a caller has to thread" do
        tokenize("- item").container.should eq(Container::Open)
        tokenize("> quoted").container.should eq(Container::Open)
        tokenize("ordinary prose").container.should eq(Container::None)
        tokenize("", container: Container::Open).container.should eq(Container::AfterBlank)
        tokenize("").container.should eq(Container::None)
        tokenize("prose", container: Container::AfterBlank).container.should eq(Container::None)
        tokenize("prose", container: Container::Open).container.should eq(Container::Open)
        tokenize("  indented", container: Container::AfterBlank).container.should eq(Container::Open)
      end

      it "does not let a fenced block open a list" do
        # A `- item` inside a fence is code in both views, so it must
        # not silence the indented block below the fence either.
        walk_kinds([
          "```",
          "- not a list",
          "```",
          "",
          "    code",
        ]).should eq([[:code], [:code], [:code], [] of Symbol, [:code]])
      end
    end
  end

  it "returns tokens in ascending, non-overlapping column order" do
    tokens = tokenize("`a` *b* **c** _d_").tokens
    tokens.each_cons(2) do |(a, b)|
      a.end_col.should be <= b.start_col
    end
    tokens.map(&.kind).should eq([:code, :emphasis, :strong, :emphasis])
  end

  describe ".tokenize_code" do
    it "returns no tokens for a line with nothing recognisable in it" do
      code_spans("  foo.bar(baz)").should be_empty
    end

    it "colours a keyword, a string and a comment on one line" do
      code_spans(%(if x == "hi" # why)).should eq([
        {0, 2, :keyword},
        {8, 12, :string},
        {13, 18, :comment},
      ])
    end

    it "runs a comment to the end of the line, from either marker" do
      code_spans("x = 1 // note").should eq([{6, 13, :comment}])
      code_spans("# whole line").should eq([{0, 12, :comment}])
    end

    it "leaves a # inside a string alone, because the string opened first" do
      code_spans(%(puts "a # b")).should eq([{5, 12, :string}])
    end

    it "leaves a quote inside a comment alone, because the comment opened first" do
      code_spans(%(# it's fine)).should eq([{0, 11, :comment}])
    end

    it "honours backslash escapes inside a string" do
      code_spans(%(x = "a\\"b" + y)).should eq([{4, 10, :string}])
    end

    it "does not tokenize a quote with no partner on the line" do
      code_spans(%(don't)).should be_empty
    end

    it "matches keywords only as whole words" do
      code_spans("endif append_end end").should eq([{17, 20, :keyword}])
    end

    it "takes single quotes as a string too, for the languages that use them" do
      code_spans("c = 'x'").should eq([{4, 7, :string}])
    end

    it "returns tokens in ascending, non-overlapping column order" do
      tokens = RaylibWidgets::SyntaxHighlighter.tokenize_code(%(def f() { return "a" } // end)).tokens
      tokens.each_cons(2) do |(a, b)|
        a.end_col.should be <= b.start_col
      end
      tokens.map(&.kind).should eq([:keyword, :keyword, :string, :comment])
    end

    it "ignores nothing about a line's indentation, so columns stay absolute" do
      code_spans("    return 1").should eq([{4, 10, :keyword}])
    end
  end

  # Ticket #160. The property every example in here is a face of: a
  # recognised language does better, and everything else does exactly
  # what it did before.
  describe ".language" do
    it "reads an extension with or without its dot, and either case" do
      lang = RaylibWidgets::SyntaxHighlighter::CRYSTAL
      RaylibWidgets::SyntaxHighlighter.language("cr").should eq(lang)
      RaylibWidgets::SyntaxHighlighter.language(".cr").should eq(lang)
      RaylibWidgets::SyntaxHighlighter.language("Crystal").should eq(lang)
      RaylibWidgets::SyntaxHighlighter.language(" .CR ").should eq(lang)
    end

    it "falls back to the shared rules for an unknown tag and for none" do
      shared = RaylibWidgets::SyntaxHighlighter::SHARED
      RaylibWidgets::SyntaxHighlighter.language("wombat").should eq(shared)
      RaylibWidgets::SyntaxHighlighter.language("").should eq(shared)
      RaylibWidgets::SyntaxHighlighter.language(nil).should eq(shared)
    end

    it "maps every spelling of a language onto the same profile" do
      shell = RaylibWidgets::SyntaxHighlighter::SHELL
      {"sh", "bash", "zsh", "shell", ".sh"}.each do |tag|
        RaylibWidgets::SyntaxHighlighter.language(tag).should eq(shell)
      end
    end
  end

  describe ".fence_language" do
    it "takes the first word of a fence's info string" do
      RaylibWidgets::SyntaxHighlighter.fence_language("```crystal").should eq("crystal")
      RaylibWidgets::SyntaxHighlighter.fence_language("```crystal linenos").should eq("crystal")
      RaylibWidgets::SyntaxHighlighter.fence_language("   ```sql  ").should eq("sql")
    end

    it "is nil for a bare fence and for a line that is not one" do
      RaylibWidgets::SyntaxHighlighter.fence_language("```").should be_nil
      RaylibWidgets::SyntaxHighlighter.fence_language("```   ").should be_nil
      RaylibWidgets::SyntaxHighlighter.fence_language("def greet").should be_nil
    end

    it "does not read the extra backticks of a long fence as a tag" do
      RaylibWidgets::SyntaxHighlighter.fence_language("````crystal").should eq("crystal")
      RaylibWidgets::SyntaxHighlighter.fence_language("````").should be_nil
    end
  end

  describe ".tokenize_code with a language" do
    # The pair that is the whole argument for a table existing: `--` and
    # `#` mean the opposite things in SQL and in the shared rules, so one
    # line coloured both ways is two different lines.
    it "reads -- as a comment in SQL and as prose everywhere else" do
      code_spans("-- a note", "sql").should eq([{0, 9, :comment}])
      code_spans("-- a note", nil).should be_empty
    end

    it "reads # as a comment in the shared rules and as prose in SQL" do
      code_spans("x # a note", nil).should eq([{2, 10, :comment}])
      code_spans("x # a note", "sql").should be_empty
    end

    it "matches SQL keywords however they are shouted" do
      code_spans("SELECT 1", "sql").should eq([{0, 6, :keyword}])
      code_spans("select 1", "sql").should eq([{0, 6, :keyword}])
      # And case-folding is per-language, not global: Crystal's `End` is
      # a constant, not the keyword.
      code_spans("End", "cr").should be_empty
      code_spans("end", "cr").should eq([{0, 3, :keyword}])
    end

    it "leaves an apostrophe alone in Nix, which has no single-quoted string" do
      # The shared rules see an opener with a partner and colour six
      # characters of identifier; Nix has no `'` quote at all, so `let`
      # is the only token on the line.
      code_spans("let foo' = bar'", "nix").should eq([{0, 3, :keyword}])
      code_spans("let foo' = bar'", nil).should eq([{0, 3, :keyword}, {7, 15, :string}])
    end

    it "colours a language's own keywords that the shared set never had" do
      code_spans("elif x:", "py").should eq([{0, 4, :keyword}])
      code_spans("elif x:", nil).should eq([{0, 4, :keyword}])
      # `fi` and `esac` are shell-only; the shared set deliberately
      # refuses words that are ordinary identifiers elsewhere.
      code_spans("fi", "sh").should eq([{0, 2, :keyword}])
      code_spans("fi", nil).should be_empty
    end

    it "gives an unknown language exactly the rules it had before #160" do
      line = %(def f() { return "a" } // end)
      code_spans(line, "wombat").should eq(code_spans(line))
      code_spans(line, nil).should eq(code_spans(line))
    end
  end

  # Ticket #165. The state `CodeResult#open` carries, and the four
  # constructs that were uncoloured without it.
  describe ".tokenize_code across lines" do
    it "colours a block comment from its opener to its closer" do
      code_block_spans([
        "select 1; /* two",
        "commented",
        "lines */ select 2;",
      ], "sql").should eq([
        [{0, 6, :keyword}, {10, 16, :comment}],
        [{0, 9, :comment}],
        [{0, 8, :comment}, {9, 15, :keyword}],
      ])
    end

    it "leaves the block open until the closer turns up" do
      code_block_open(["/* one", "two"], "sql").should_not be_nil
      code_block_open(["/* one", "two */"], "sql").should be_nil
    end

    it "hands back the delimiter it is inside, not merely a flag" do
      # Which delimiter opened the block is the part a caller cannot
      # recompute: `#tokenize_code` needs the closer to look for, and
      # the kind to paint the lines between with.
      open = code_block_open([%(x = """doc)], "py")
      open.should_not be_nil
      open.try(&.close).should eq(%("""))
      open.try(&.kind).should eq(:string)
    end

    it "takes a whole line inside a block, markers and all" do
      # A `#` in the middle of a block comment is not a comment, and a
      # keyword in there is not a keyword -- the block already owns the
      # line, so nothing else gets to scan it.
      code_block_spans(["/* a", "select # x", "*/"], "sql").should eq([
        [{0, 4, :comment}],
        [{0, 10, :comment}],
        [{0, 2, :comment}],
      ])
    end

    it "gives an empty line inside a block no token and keeps it open" do
      code_block_spans(["/*", "", "*/"], "sql").should eq([
        [{0, 2, :comment}],
        [] of Tuple(Int32, Int32, Symbol),
        [{0, 2, :comment}],
      ])
      code_block_open(["/*", ""], "sql").should_not be_nil
    end

    it "colours a Python docstring, on one line and across several" do
      # The one-line form used to come back as an empty string, its
      # text, and another empty string.
      code_spans(%("""doc"""), "py").should eq([{0, 9, :string}])
      code_block_spans([%(def f():), %(    """what), %(    it does"""), %(    return 1)], "py")
        .should eq([
          [{0, 3, :keyword}],
          [{4, 11, :string}],
          [{0, 14, :string}],
          [{4, 10, :keyword}],
        ])
    end

    it "reads an empty docstring as closed rather than as an opener" do
      # The closer is searched for *past* the opener, so the second
      # triple is a closer and not the same three characters again.
      code_spans(%(""""""), "py").should eq([{0, 6, :string}])
      code_block_open([%(""""""), "x"], "py").should be_nil
    end

    it "colours both of Python's triple forms" do
      code_spans(%('''doc'''), "py").should eq([{0, 9, :string}])
    end

    it "colours a Nix indented string, which is most of a derivation" do
      code_block_spans([
        "buildPhase = ''",
        "  make all",
        "'';",
      ], "nix").should eq([
        [{13, 15, :string}],
        [{0, 10, :string}],
        [{0, 2, :string}],
      ])
    end

    it "does not open a Nix string on an identifier's own apostrophes" do
      # `foo''` is one Nix identifier. An opener that ignored its left
      # neighbour would turn every line below it into a string -- the
      # bug the NIX profile exists to prevent, one line at a time.
      code_spans("let foo'' = 1;", "nix").should eq([{0, 3, :keyword}])
      code_block_open(["let foo'' = 1;"], "nix").should be_nil
    end

    it "keeps the shared rules blockless, so an unknown tag cannot run away" do
      RaylibWidgets::SyntaxHighlighter::SHARED.blocks.should be_empty
      # `/*` under the fallback is what it always was: two characters of
      # ordinary text, and the lines below it untouched.
      code_block_spans(["/* one", "two"], "wombat").should eq([
        [] of Tuple(Int32, Int32, Symbol),
        [] of Tuple(Int32, Int32, Symbol),
      ])
      code_block_open(["/* one", "two"], "wombat").should be_nil
    end

    it "still refuses to colour an unclosed quote, which is not the same case" do
      # A half-typed string is the ordinary state of a line being
      # edited; an unclosed `/*` is a block comment whose closer is
      # further down. Only the second one earns the rest of the line.
      code_spans(%(x = "half), "sql").should be_empty
      code_spans("x = /* half", "sql").should eq([{4, 11, :comment}])
    end

    it "resumes ordinary scanning after the closer on the same line" do
      code_block_spans([%(a = """doc), %(more""" + b # tail)], "py").should eq([
        [{4, 10, :string}],
        [{0, 7, :string}, {12, 18, :comment}],
      ])
    end

    it "colours a Go raw string, which is the language's here-doc" do
      code_block_spans(["q := `SELECT", "  1`"], "go").should eq([
        [{5, 12, :string}],
        [{0, 4, :string}],
      ])
    end

    it "colours a JavaScript template literal across its lines" do
      code_block_spans(["const t = `<p>", "hi</p>`;"], "ts").should eq([
        [{0, 5, :keyword}, {10, 14, :string}],
        [{0, 7, :string}],
      ])
    end

    it "colours a Java text block, and the Javadoc above it" do
      code_block_spans([
        "/** Returns",
        " * the query. */",
        "String q = \"\"\"",
        "  select 1\"\"\";",
      ], "java").should eq([
        [{0, 11, :comment}],
        [{0, 16, :comment}],
        [{11, 14, :string}],
        [{0, 13, :string}],
      ])
    end

    it "colours an HTML comment, which is the only comment HTML has" do
      code_block_spans(["<!-- a note", "over two lines -->"], "html").should eq([
        [{0, 11, :comment}],
        [{0, 18, :comment}],
      ])
    end

    it "colours a CSS comment, which is the only comment CSS has" do
      code_block_spans(["/* the header", "   rules */", "a { color: red }"], "css").should eq([
        [{0, 13, :comment}],
        [{0, 11, :comment}],
        [] of Tuple(Int32, Int32, Symbol),
      ])
    end

    it "carries no block state when the caller does not thread it" do
      # The pre-#165 call, and the one a caller colouring a single line
      # in isolation has to make: the second line knows nothing about
      # the first, exactly as before.
      code_spans("commented", "sql").should be_empty
    end
  end

  # Ticket #165's other half. Every example in here is a line that
  # `SHARED` gets *wrong* rather than merely leaves plain -- which is
  # the bar a new profile had to clear, since an uncoloured construct
  # costs nothing and a miscoloured one contradicts the reading view.
  describe "the profiles added for their failures" do
    it "stops reading a C preprocessor directive as a comment" do
      # The first line of most C files, grey from column zero under the
      # shared rules because `#` opens a comment there.
      code_spans("#include <stdio.h>", nil).should eq([{0, 18, :comment}])
      code_spans("#include <stdio.h>", "c").should eq([{1, 8, :keyword}])
    end

    it "leaves C's new and old alone, since C shares C++'s profile" do
      code_spans("int new = 1;", "c").should eq([{0, 3, :keyword}])
    end

    it "stops reading a CSS hex colour as a comment" do
      code_spans("color: #fff;", nil).should eq([{7, 12, :comment}])
      code_spans("color: #fff;", "css").should be_empty
    end

    it "does not read a stray // as a comment in CSS, which has none" do
      code_spans("a { top: 0 } // sass", nil).should eq([{13, 20, :comment}])
      code_spans("a { top: 0 } // sass", "css").should be_empty
    end

    it "colours the five CSS words that are never anything else" do
      code_spans("  color: red !important;", "css").should eq([{14, 23, :keyword}])
    end

    it "stops colouring end as a keyword in Go, where it is a variable" do
      code_spans("start, end := 0, 1", nil).should eq([{7, 10, :keyword}])
      code_spans("start, end := 0, 1", "go").should be_empty
      # And the words Go actually reserves, which the shared set lacks.
      code_spans("go func() {}", "go").should eq([{0, 2, :keyword}, {3, 7, :keyword}])
      code_spans("select {}", "go").should eq([{0, 6, :keyword}])
    end

    it "stops reading a Rust lifetime as a string" do
      # Nix's apostrophe rule in a second language: two lifetimes on one
      # signature pair up under the shared rules and colour nine
      # characters of type in string pink.
      line = "fn f<'a>(x: &'a str) {}"
      code_spans(line, nil).should eq([{0, 2, :keyword}, {5, 14, :string}])
      code_spans(line, "rs").should eq([{0, 2, :keyword}])
    end

    it "stops reading a Rust attribute as a comment" do
      code_spans("#[derive(Debug)]", nil).should eq([{0, 16, :comment}])
      code_spans("#[derive(Debug)]", "rust").should be_empty
    end

    it "stops reading a JavaScript private field as a comment" do
      code_spans("this.#count += 1;", nil).should eq([{0, 4, :keyword}, {5, 17, :comment}])
      code_spans("this.#count += 1;", "js").should eq([{0, 4, :keyword}])
    end

    it "leaves JavaScript's contextual keywords plain" do
      # `type` is reserved in a TypeScript alias and an ordinary
      # identifier three lines later, so it is not in the set.
      code_spans("const type = req.query.type", "ts").should eq([{0, 5, :keyword}])
    end

    it "stops reading a URL in HTML prose as a comment" do
      code_spans("see http://x.test now", nil).should eq([{9, 21, :comment}])
      code_spans("see http://x.test now", "html").should be_empty
    end

    it "colours HTML's attribute values and nothing else" do
      # `for` and `class` are attribute names here, not keywords; the
      # shared rules colour them because they are keywords in Java.
      line = %(<label for="x" class="y">)
      code_spans(line, nil).should eq([
        {7, 10, :keyword}, {11, 14, :string},
        {15, 20, :keyword}, {21, 24, :string},
      ])
      code_spans(line, "html").should eq([{11, 14, :string}, {21, 24, :string}])
    end

    it "maps every spelling of the new languages onto one profile each" do
      {
        RaylibWidgets::SyntaxHighlighter::C          => {"c", "h", "cpp", "cc", "hpp", ".c"},
        RaylibWidgets::SyntaxHighlighter::JAVASCRIPT => {"js", "ts", "tsx", "javascript", ".ts"},
        RaylibWidgets::SyntaxHighlighter::RUST       => {"rs", "rust", ".rs"},
        RaylibWidgets::SyntaxHighlighter::HTML       => {"html", "htm", "xml", "svg"},
      }.each do |profile, tags|
        tags.each { |tag| RaylibWidgets::SyntaxHighlighter.language(tag).should eq(profile) }
      end
    end

    it "keeps every profile's markers non-empty, which a typo would not" do
      # A `""` in `line_comments` matches at every column and turns the
      # whole block into a comment; a `""` closer closes immediately.
      # Cheap to assert once for the whole table rather than to
      # rediscover from a screenshot.
      RaylibWidgets::SyntaxHighlighter::LANGUAGES.each_value do |language|
        language.line_comments.each(&.should_not(be_empty))
        language.blocks.each do |delimiter|
          delimiter.open.should_not be_empty
          delimiter.close.should_not be_empty
        end
      end
    end
  end
end
