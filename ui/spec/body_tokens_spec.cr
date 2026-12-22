require "./spec_helper"
require "../src/burl_ui/body_tokens"
require "../src/burl_ui/body_display"

# The whole-buffer tokenise lifted out of `App#body_line_tokens` by
# ticket #34. It was previously reachable only through a private method
# on a raylib-linked class, i.e. only through a golden render; these are
# the first direct assertions on it, and the ones that matter are the
# two properties the cache in front of it must not break.
describe Burl::UI::BodyTokens do
  describe ".for_lines" do
    it "carries fenced-code state across lines, so a run started above colours the lines below" do
      # The reason this function is not virtualised to the visible rows,
      # stated as a test: with the fence out of the window, line 3 is
      # still code.
      lines = Burl::UI::BodyTokens.for_lines(["```", "not a *heading*", "# not a heading", "```", "after"])
      # Lines 2 and 3 used to be asserted as a bare `[:code]` each.
      # Since ticket #157 the contents of a fence go through
      # `tokenize_code`, so they come back as the runs that tokenizer
      # finds -- `not` is a keyword in the shared set, and `#` opens a
      # comment in every language that has one. What these two lines
      # prove is unchanged (neither is emphasis, neither is a heading);
      # the kinds they prove it with are now the code tokenizer's, which
      # is precisely what the reading view has drawn there since #85.
      lines[1].map(&.kind).should eq [:keyword, :code]
      lines[2].map(&.kind).should eq [:comment]
      lines[0].map(&.kind).should eq [:code]
      lines[3].map(&.kind).should eq [:code]
      lines[4].map(&.kind).should_not eq [:code]
    end

    # Ticket #157's first half, and the reason it was a ticket: the
    # colour was never the question. `TOKEN_COLORS` was shared already;
    # what differed was that only one of the two views ran the *code*
    # tokenizer over the lines between the fences.
    describe "a fenced block's contents" do
      it "runs the code tokenizer over the lines inside a fence" do
        lines = Burl::UI::BodyTokens.for_lines(["```crystal", "def greet", "end", "```"])
        # `def` and `end` blue, `greet` still the block's own green --
        # the same three runs `markdown-palette-reading` photographs.
        lines[1].map(&.kind).should eq [:keyword, :code]
        lines[1].map { |t| {t.start_col, t.end_col} }.should eq [{0, 3}, {3, 9}]
        lines[2].map(&.kind).should eq [:keyword]
      end

      it "tiles the whole line, so the uncoloured parts stay code and not prose" do
        # `App#token_runs` fills any gap with `:plain`, which is body-text
        # grey. Leaving one would put the *background* of a fenced line in
        # the wrong colour, which is the bug this ticket is about, only
        # inverted.
        tokens = Burl::UI::BodyTokens.for_lines(["```", %(x = "hi" # why), "```"])[1]
        tokens.map(&.kind).should eq [:code, :string, :code, :comment]
        tokens.first.start_col.should eq 0
        tokens.each_cons(2) { |(a, b)| a.end_col.should eq b.start_col }
        tokens.last.end_col.should eq %(x = "hi" # why).size
      end

      it "leaves a line with nothing to colour as one whole-line :code token" do
        Burl::UI::BodyTokens.for_lines(["```", "foo.bar(baz)", "```"])[1]
          .map(&.kind).should eq [:code]
      end
    end

    # Paul, 2026-12-22 (note 2905, choice C): a ```recipe fence is drawn as
    # a recipe note is. The step words have a kind of their own and not
    # none, so the spell check still knows that they are not prose.
    describe "a recipe fence" do
      step = %(Tasks of [[Inbox]] with status "open" as late)

      it "draws its steps in the text ink and its links as links" do
        lines = Burl::UI::BodyTokens.for_lines(["```recipe", step, "```", "after"])
        lines[1].map { |t| {step[t.start_col...t.end_col], t.kind} }
          .should eq [{"Tasks of ", :step}, {"[[Inbox]]", :link}, {" with status \"open\" as late", :step}]
        lines[0].map(&.kind).should eq [:code]
        lines[2].map(&.kind).should eq [:code]
        lines[3].map(&.kind).should_not contain :step
      end

      it "finds the links that a recipe note's line has, at the same columns" do
        fence = Burl::UI::BodyTokens.for_lines(["```recipe", step, "```"])[1]
        note = Burl::UI::BodyTokens.for_lines([step], markdown: false)[0]
        fence.select(&.kind.== :link).should eq note
      end

      it "is no recipe with another word on the opening line, or in the next fence" do
        lines = Burl::UI::BodyTokens.for_lines(["```recipe note", step, "```", "```", step, "```"])
        lines[1].map(&.kind).should contain :code
        lines[4].map(&.kind).should contain :code
        lines = Burl::UI::BodyTokens.for_lines(["```recipe", step, "```", "```", step, "```"])
        lines[4].map(&.kind).should contain :code
      end

      it "leaves a blank line with no tokens" do
        Burl::UI::BodyTokens.for_lines(["```recipe", "", "```"])[1].should be_empty
      end
    end

    # Ticket #160's other half: a note that *is* a source file. The
    # profile arrives from `notes.extension` (through
    # `App#code_language`) instead of from a fence line, and everything
    # downstream of that is the machinery #157 already built.
    describe "a code note" do
      it "tokenizes every line as code, with no fence anywhere" do
        lines = Burl::UI::BodyTokens.for_lines(
          ["def greet", "  puts 1", "end"],
          RaylibWidgets::SyntaxHighlighter::CRYSTAL)
        lines[0].map(&.kind).should eq [:keyword, :code]
        lines[2].map(&.kind).should eq [:keyword]
      end

      it "reads `#` as a comment and not as a heading" do
        # **The one that says a code note is not markdown-with-a-hint.**
        # Run the markdown lexer first and this line is an h1; run it as
        # Python and it is a comment. Every `#` in a shell script, a Nix
        # expression and a Python file is on the wrong side of that.
        tokens = Burl::UI::BodyTokens.for_lines(
          ["# not a heading"], RaylibWidgets::SyntaxHighlighter::PYTHON)[0]
        tokens.map(&.kind).should eq [:comment]
      end

      it "reads a line of three backticks as three backticks" do
        # A code note has no fences to open or close, so a line that
        # looks like one is source. Anything else would make a note
        # containing a markdown example uncolourable from that line on.
        tokens = Burl::UI::BodyTokens.for_lines(
          ["```", "def greet", "```"], RaylibWidgets::SyntaxHighlighter::CRYSTAL)
        # Still tokenized as code either side of it -- no state was
        # entered and none was left.
        tokens[1].map(&.kind).should eq [:keyword, :code]
        tokens[0].map(&.kind).should eq [:code]
        tokens[2].map(&.kind).should eq [:code]
      end

      it "tiles every line, so nothing falls back to prose grey" do
        # `App#token_runs` fills a gap with `:plain`, which is body-text
        # grey. The whole buffer is inside the block here, so a gap
        # anywhere would draw a stripe of prose through a source file.
        line = %(x = "hi" # why)
        tokens = Burl::UI::BodyTokens.for_lines([line], RaylibWidgets::SyntaxHighlighter::PYTHON)[0]
        tokens.first.start_col.should eq 0
        tokens.each_cons(2) { |(a, b)| a.end_col.should eq b.start_col }
        tokens.last.end_col.should eq line.size
      end

      it "gives an unknown or absent extension exactly the shared rules" do
        # The degradation promise, asserted by comparing against the
        # profile itself rather than by describing it: a note whose
        # extension is `.wombat` -- or which has none -- is coloured as
        # `SHARED`, which is byte-for-byte what every fenced block got
        # before any of this landed.
        line = %(x = "hi" # why)
        shared = Burl::UI::BodyTokens.for_lines([line], RaylibWidgets::SyntaxHighlighter::SHARED)
        Burl::UI::BodyTokens.for_lines(
          [line], RaylibWidgets::SyntaxHighlighter.language(".wombat")).should eq(shared)
        Burl::UI::BodyTokens.for_lines(
          [line], RaylibWidgets::SyntaxHighlighter.language(nil)).should eq(shared)
      end

      it "reaches the same profile from an extension as from a fence tag" do
        # `.cr` and ```` ```crystal ```` are one question asked by two
        # callers, and the answer has to be one answer -- a note whose
        # extension is `.cr` and a block tagged `crystal` had better look
        # the same.
        body = ["def greet", "  puts 1", "end"]
        from_extension = Burl::UI::BodyTokens.for_lines(
          body, RaylibWidgets::SyntaxHighlighter.language(".cr"))
        fenced = Burl::UI::BodyTokens.for_lines(["```crystal"] + body + ["```"])
        from_extension.should eq(fenced[1, body.size])
      end

      it "drops a wikilink inside a code note, the way a fence already does" do
        # Not a new rule and not a special case: `#code_tokens` tiles the
        # line, and `#with_link_tokens` drops any link that overlaps an
        # existing token. A `[[link]]` in a source file is text in a
        # source file.
        tokens = Burl::UI::BodyTokens.for_lines(
          ["see [[Getting started]]"], RaylibWidgets::SyntaxHighlighter::CRYSTAL)[0]
        tokens.map(&.kind).should_not contain :link
      end

      it "is the markdown walk again when no language is given" do
        # `nil` is every format that is not `code`, and it has to be the
        # old behaviour untouched -- this is the same assertion the
        # fence examples above make, restated as "the new parameter
        # defaults to doing nothing".
        lines = ["# a heading", "```crystal", "def greet", "```"]
        Burl::UI::BodyTokens.for_lines(lines, nil)
          .should eq(Burl::UI::BodyTokens.for_lines(lines))
      end

      it "highlights a fence with no language tag, because the reading view does" do
        # #157's decision, and the half of it ticket #160 did not
        # change: an untagged fence is highlighted rather than left
        # flat, because `app_markdown.cr` highlights it, and matching
        # the reading view is the entire point.
        #
        # What #160 changed is *why* the two lines below are equal. It
        # used to be that the tag was never consulted at all; it is now
        # that `ruby` is not in `SyntaxHighlighter::LANGUAGES`, so it
        # resolves to `SHARED` -- which is exactly the language-less rule
        # set this comparison used to be about. That is the degradation
        # promise stated as an assertion: an unrecognised tag colours a
        # block the way every tag did before #160.
        tagged = Burl::UI::BodyTokens.for_lines(["```ruby", "def f", "```"])[1]
        untagged = Burl::UI::BodyTokens.for_lines(["```", "def f", "```"])[1]
        untagged.should eq tagged
        untagged.map(&.kind).should eq [:keyword, :code]
      end

      it "colours a fence by its tag when the tag names a language it knows" do
        # The other side of #160, and the one that would have been
        # impossible to write before it: `--` is a comment in SQL and
        # prose in the fallback, so the same line inside two differently
        # tagged fences is two different colourings. If this ever comes
        # back equal, the editing view has stopped reading the tag and
        # the reading view has not -- which is #157's drift again, one
        # ticket later.
        sql = Burl::UI::BodyTokens.for_lines(["```sql", "-- a note", "```"])[1]
        bare = Burl::UI::BodyTokens.for_lines(["```", "-- a note", "```"])[1]
        sql.map(&.kind).should eq [:comment]
        bare.map(&.kind).should eq [:code]
        sql.should_not eq bare
      end

      it "takes the tag off the fence line, which is all the editor has" do
        # The reading view gets its tag from cmark's `fence_info`; there
        # is no parse tree here, so it comes off the opening fence line
        # itself. Both funnel into `SyntaxHighlighter.language`, so an
        # indented fence and a tag with a modifier after it have to reach
        # the same profile the parser would have found.
        indented = Burl::UI::BodyTokens.for_lines(["  ```sql linenos", "-- a note", "```"])[1]
        indented.map(&.kind).should eq [:comment]
      end

      it "resolves each fence's tag separately down one buffer" do
        # The profile is threaded like `in_code_block` is, so a second
        # block must not inherit the first one's language. Two fences,
        # the same line, opposite answers.
        lines = Burl::UI::BodyTokens.for_lines(
          ["```sql", "-- a note", "```", "", "```", "-- a note", "```"])
        lines[1].map(&.kind).should eq [:comment]
        lines[5].map(&.kind).should eq [:code]
      end

      it "leaves the fence lines themselves as one :code run" do
        # Opening and closing both belong to the block, and neither is
        # source; `tokenize_code` would find a keyword in ```` ```end ````.
        lines = Burl::UI::BodyTokens.for_lines(["```end", "x", "```"])
        lines[0].map(&.kind).should eq [:code]
        lines[2].map(&.kind).should eq [:code]
      end

      it "still drops a wikilink written inside a fence" do
        # `#with_link_tokens` drops a link that overlaps an existing
        # token, and the tiling above keeps every column covered -- so a
        # fenced `[[link]]` is drawn verbatim and is not clickable,
        # matching `app_markdown.cr`'s code-block branch.
        lines = Burl::UI::BodyTokens.for_lines(["```", "see [[Getting started]]", "```"])
        lines[1].map(&.kind).should_not contain :link
      end

      it "leaves a blank line inside a fence with no tokens at all" do
        Burl::UI::BodyTokens.for_lines(["```", "", "```"])[1].should be_empty
      end
    end

    # #157's second half. The rule and its one ambiguous case live in
    # `SyntaxHighlighter` and are asserted there; what this pins is that
    # the state reaches it -- a caller that forgot to thread
    # `Result#paragraph` would turn every setext underline into a rule.
    describe "thematic breaks" do
      it "marks a rule standing on its own" do
        lines = Burl::UI::BodyTokens.for_lines(["above", "", "---", "", "below"])
        lines[2].map(&.kind).should eq [:marker]
      end

      it "leaves a setext heading's underline alone" do
        lines = Burl::UI::BodyTokens.for_lines(["A title", "---", "", "---"])
        lines[1].should be_empty
        lines[3].map(&.kind).should eq [:marker]
      end

      it "is not a rule inside a fence" do
        Burl::UI::BodyTokens.for_lines(["```", "---", "```"])[1]
          .map(&.kind).should eq [:code]
      end

      it "is code inside an indented block, which is what it always was" do
        # #157 left `    ---` uncoloured because the lexer could not
        # prove it was not inside an indented block. #161 gave it the
        # proof, and the answer the reading view has always drawn: a
        # code block containing three dashes.
        Burl::UI::BodyTokens.for_lines(["above", "", "    ---"])[2]
          .map(&.kind).should eq [:code]
      end
    end

    # Ticket #161, and the same shape as the fenced block above it: the
    # colour was never the question. cmark reports a four-space block as
    # a code block, so the reading view has run the code tokenizer over
    # one since #85 while this side had no rule for it at all.
    describe "an indented block's contents" do
      it "runs the code tokenizer over an indented block" do
        lines = Burl::UI::BodyTokens.for_lines(["Above.", "", "    def greet", "", "after"])
        # `def` blue and `greet` the block's own green -- the same runs
        # a fenced block gets, because the reading view gives both the
        # same treatment under the same `SHARED` profile. The indent is
        # the extra run a fenced line does not have, and it is `:code`
        # for the reason the tiling exists at all: it is inside the
        # block, and body grey there would be the bug this fixes.
        lines[2].map(&.kind).should eq [:code, :keyword, :code]
        lines[2].map { |t| {t.start_col, t.end_col} }.should eq [{0, 4}, {4, 7}, {7, 13}]
        lines[4].should be_empty
      end

      it "tiles the whole line, indent included" do
        # The leading spaces are part of the block in the reading view
        # and are `Palette::CODE` there; a gap here would be `:plain`
        # body grey, which is the bug this ticket is about.
        tokens = Burl::UI::BodyTokens.for_lines(["", "    foo.bar(baz)"])[1]
        tokens.map(&.kind).should eq [:code]
        tokens.first.start_col.should eq 0
        tokens.last.end_col.should eq "    foo.bar(baz)".size
      end

      it "leaves an indented line inside a list item as prose" do
        # The case the lexer refuses, asserted rather than assumed:
        # four spaces under a bullet is the item's hanging indent and
        # the reading view draws it as the item's text.
        lines = Burl::UI::BodyTokens.for_lines(["- item", "", "    still the item"])
        lines[2].should be_empty
      end

      it "does not colour the markup inside the block" do
        lines = Burl::UI::BodyTokens.for_lines(["", "    # not a heading", "", "    - not a bullet"])
        # `#` opens a comment in the shared profile, exactly as it does
        # inside a bare fence; what it is not is a `:heading`.
        lines[1].map(&.kind).should eq [:code, :comment]
        # `not` is a keyword in the shared set; what the bullet is not
        # is a `:marker`, and the run starting at column 0 covers it.
        lines[3].map(&.kind).should eq [:code, :keyword, :code]
        lines[3].first.start_col.should eq 0
      end
    end

    # Ticket #321. The indented-block rule directly above is right for
    # markdown and was being applied to every buffer, because
    # `code_language` answered for `'code'` and nothing answered for
    # anything else. These are the assertions for the buffer that is
    # neither.
    describe "a buffer that is not markdown" do
      # The bug, in the shape it was reported in: a todo.txt note whose
      # tasks are indented under their parents. Four spaces after a
      # blank line is an indented code block to the markdown lexer, and
      # `SHARED`'s keyword set is generic English -- so "this" and
      # "with" came back as `:keyword` and the rest of the line as
      # `:code`, in a grammar where the indent means "subtask".
      it "leaves an indented line as prose instead of an indented code block" do
        body = ["Plan the release +burl", "", "    Ask Paul which version this lands in @phone"]
        Burl::UI::BodyTokens.for_lines(body, nil, markdown: false)[2].should be_empty
      end

      it "is the *only* thing that changed: markdown still gets the block" do
        # The other half of the same example, and the one that says the
        # rule was not removed. If this ever comes back empty, #161 has
        # been undone rather than scoped.
        body = ["Plan the release +burl", "", "    Ask Paul which version this lands in @phone"]
        Burl::UI::BodyTokens.for_lines(body)[2].map(&.kind).should eq [:code, :keyword, :code]
      end

      it "reads no heading, emphasis, bullet or fence in it either" do
        # Not four exceptions bolted onto the markdown walk -- there is
        # no markdown walk. A `#` in a plain note is a `#`, and
        # `HtmlExport#render_body` has said so since it was written:
        # only `"markdown"` goes through cmark, every other format is a
        # `<pre>` of its own source.
        lines = Burl::UI::BodyTokens.for_lines(
          ["# not a heading", "a **not strong** and *not emphasis*", "- not a bullet",
           "```", "def not_code", "```"], nil, markdown: false)
        lines.each { |tokens| tokens.should be_empty }
      end

      it "still colours a wikilink and a URL, which are not markdown's" do
        # `WikiLinks` reads bodies without caring what format they are,
        # which is why a `[[link]]` in a todo.txt note is in the `links`
        # table and is followed by Ctrl+Enter. The editing view has to
        # agree with that, and this is the whole of what the prose walk
        # keeps.
        wiki = "    see [[Getting started]]"
        lines = Burl::UI::BodyTokens.for_lines(
          [wiki, "    or https://example.test/x"], nil, markdown: false)
        lines[0].map(&.kind).should eq [:link]
        wiki[lines[0][0].start_col...lines[0][0].end_col].should eq "[[Getting started]]"
        lines[1].map(&.kind).should eq [:link]
      end

      it "is the wikilink the markdown walk was dropping at that indent" do
        # Not a new rule, and the reason this defect cost more than a
        # colour: an indented code block *tiles* the line, and
        # `#with_link_tokens` drops a link overlapping a token. So the
        # same line was losing its link run entirely -- which is what
        # `todotxt-indented-lines-are-not-code`'s `body_links` rule
        # asserts from the other end.
        markdown = Burl::UI::BodyTokens.for_lines(["", "    see [[Getting started]]"])
        markdown[1].map(&.kind).should_not contain :link
      end

      it "defaults to the markdown walk, so every existing caller is unmoved" do
        lines = ["# a heading", "", "    an indented block"]
        Burl::UI::BodyTokens.for_lines(lines, nil, markdown: true)
          .should eq(Burl::UI::BodyTokens.for_lines(lines))
      end

      it "is outranked by a code note's language, which cannot also be markdown" do
        # `App#body_line_tokens` passes `markdown: false` for `'code'`
        # along with every other non-markdown format, so the two
        # arguments arrive together and the code arm has to win.
        body = ["def greet", "  puts 1", "end"]
        crystal = RaylibWidgets::SyntaxHighlighter::CRYSTAL
        Burl::UI::BodyTokens.for_lines(body, crystal, markdown: false)
          .should eq(Burl::UI::BodyTokens.for_lines(body, crystal))
      end
    end

    it "returns one entry per logical line, in order" do
      Burl::UI::BodyTokens.for_lines(["# a", "b", "## c"]).size.should eq 3
    end

    it "tokenises an empty buffer's single empty line" do
      Burl::UI::BodyTokens.for_lines([""]).should eq [[] of Burl::UI::BodyTokens::Token]
    end

    it "carries #155's new kinds through to the editing view" do
      # `:strong` apart from `:emphasis`, and `:marker` at all. The
      # split is asserted in the shard's own spec; what this pins is
      # that it survives the trip through here -- `App#draw_body_pane`
      # looks each kind up in `TOKEN_COLORS`, and a kind this function
      # dropped or merged would silently fall back to `:plain` and
      # repaint the editing view in the palette #155 removed.
      lines = Burl::UI::BodyTokens.for_lines([
        "# Heading",
        "a **strong** and *emphasis*",
        "- an item",
      ])
      lines[0].map(&.kind).should eq [:heading]
      lines[1].map(&.kind).should eq [:strong, :emphasis]
      lines[2].map(&.kind).should eq [:marker]
    end

    it "keeps a wikilink out of a list marker's way" do
      # Two kinds on one line from two different scanners, and the
      # merge drops only tokens that *overlap*. A bullet never does.
      lines = Burl::UI::BodyTokens.for_lines(["- see [[Getting started]]"])
      lines[0].map(&.kind).should eq [:marker, :link]
    end
  end

  describe ".with_link_tokens" do
    it "adds a :link token spanning the whole [[...]]" do
      line = "see [[Storage engine]] first"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.size.should eq 1
      tokens[0].kind.should eq :link
      line[tokens[0].start_col...tokens[0].end_col].should eq "[[Storage engine]]"
    end

    it "agrees with WikiLinks about where the link is, per line" do
      # The agreement is by construction -- both sides are
      # `Burl::WikiLinks` -- and this is the guard on it, because the
      # editing view and the structural view must not disagree about
      # which characters are blue.
      line = "a [[One]] and [[Two|label]] b"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      refs = Burl::WikiLinks.extract(line)
      tokens.map { |t| {t.start_col, t.end_col} }.should eq refs.map { |r| {r.start, r.end_index} }
    end

    it "drops a link that overlaps an existing token rather than splitting it" do
      # `App#token_runs` requires non-overlapping ascending tokens; a
      # heading swallowing its brackets is the documented right answer.
      existing = [Burl::UI::BodyTokens::Token.new(0, 20, :heading)]
      tokens = Burl::UI::BodyTokens.with_link_tokens("# see [[Target]] x", existing)
      tokens.map(&.kind).should eq [:heading]
    end

    it "returns tokens in ascending column order once a link is merged in" do
      existing = [Burl::UI::BodyTokens::Token.new(30, 36, :code)]
      tokens = Burl::UI::BodyTokens.with_link_tokens(
        "[[Early]] ................... `code`", existing)
      tokens.map(&.start_col).should eq tokens.map(&.start_col).sort
      tokens.map(&.kind).should eq [:link, :code]
    end

    it "leaves a line with no opener untouched, without allocating a copy" do
      existing = [Burl::UI::BodyTokens::Token.new(0, 3, :heading)]
      Burl::UI::BodyTokens.with_link_tokens("# a", existing).same?(existing).should be_true
    end

    it "does not join a [[ on one line to a ]] on the next" do
      # `WikiLinks` refuses to let a link span a newline, and per-line
      # tokenising is safe *because* of that. If this ever fails, the
      # content-keyed cache's granularity is wrong too.
      lines = Burl::UI::BodyTokens.for_lines(["start [[Open", "close]] end"])
      lines.each { |t| t.map(&.kind).should_not contain :link }
    end
  end
end

# Ticket #156: an `http`/`https` URL is a `:link` run too, so the source
# view colours it and `App`'s draw loop records and follows it through
# the one path it already had.
describe Burl::UI::BodyTokens do
  describe ".with_link_tokens with URLs" do
    it "adds a :link token spanning a bare URL" do
      line = "see https://example.com/a then"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.size.should eq 1
      tokens[0].kind.should eq :link
      line[tokens[0].start_col...tokens[0].end_col].should eq "https://example.com/a"
    end

    it "gives a wikilink and a URL on the same line one token each" do
      line = "[[Target]] and https://x.test"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.map(&.kind).should eq [:link, :link]
      line[tokens[0].start_col...tokens[0].end_col].should eq "[[Target]]"
      line[tokens[1].start_col...tokens[1].end_col].should eq "https://x.test"
    end

    # The precedence `App#source_link_at` resolves a click by, asserted
    # here because this is where the *colour* is decided -- if the two
    # ever disagree, the pane draws one run blue and follows a different
    # one.
    it "lets the wikilink win when a URL is inside one" do
      line = "[[see https://x.test]]"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.size.should eq 1
      line[tokens[0].start_col...tokens[0].end_col].should eq "[[see https://x.test]]"
    end

    it "drops a URL that overlaps a markdown token rather than splitting it" do
      existing = [Burl::UI::BodyTokens::Token.new(0, 26, :heading)]
      tokens = Burl::UI::BodyTokens.with_link_tokens("# see https://example.com/", existing)
      tokens.map(&.kind).should eq [:heading]
    end

    it "leaves a line with neither an opener nor a scheme untouched" do
      existing = [Burl::UI::BodyTokens::Token.new(0, 3, :heading)]
      Burl::UI::BodyTokens.with_link_tokens("# a", existing).same?(existing).should be_true
    end

    it "does not colour a scheme burl would refuse to open" do
      ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,x"].each do |line|
        Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
          .map(&.kind).should_not contain :link
      end
    end
  end
end

# Plan note 188, slice 1 (frame T3): the source view tokenises the drawn
# text, where an embed has lost its id and reads as an unbound link, so
# its `!` is found on the buffer line and widened back in here.
describe "BodyTokens.widen_links and BodyDisplay.embed_bangs" do
  id = "00000000000000000000000000000188"

  it "colours an embed's ! as part of its link in the drawn text" do
    buffer = "![[A nested note::#{id}|Depth 2]]"
    runs = Burl::UI::BodyDisplay.runs(buffer)
    drawn = Burl::UI::BodyDisplay.visible(buffer, runs)
    bangs = Burl::UI::BodyDisplay.embed_bangs(buffer, runs)
    bangs.should eq([0])
    tokens = Burl::UI::BodyTokens.with_link_tokens(drawn, [] of Burl::UI::BodyTokens::Token)
    # The drawn text alone starts the link at `[[` ...
    tokens.map { |t| {t.start_col, t.kind} }.should eq([{1, :link}])
    # ... and widened, at the `!`.
    Burl::UI::BodyTokens.widen_links(tokens, bangs).map { |t| {t.start_col, t.end_col} }
      .should eq([{0, drawn.size}])
  end

  it "maps the ! to drawn columns past an earlier bound link's hidden id" do
    buffer = "[[Getting started::#{id}]] then ![[A::#{id}]]"
    runs = Burl::UI::BodyDisplay.runs(buffer)
    drawn = Burl::UI::BodyDisplay.visible(buffer, runs)
    bangs = Burl::UI::BodyDisplay.embed_bangs(buffer, runs)
    bangs.map { |c| drawn[c] }.should eq(['!'])
  end

  it "leaves the ! of an unbound ![[Title]] as prose" do
    buffer = "![[A nested note]]"
    runs = Burl::UI::BodyDisplay.runs(buffer)
    Burl::UI::BodyDisplay.embed_bangs(buffer, runs).should be_empty
    tokens = Burl::UI::BodyTokens.with_link_tokens(buffer, [] of Burl::UI::BodyTokens::Token)
    Burl::UI::BodyTokens.widen_links(tokens, [] of Int32).first.start_col.should eq(1)
  end
end
