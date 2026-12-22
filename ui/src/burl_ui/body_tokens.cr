require "raylib-widgets/syntax_highlighter"
require "burl-backend/burl"
require "./external_links"

module Burl
  module UI
    # The editing view's whole-buffer tokenise: `SyntaxHighlighter`'s
    # markdown tokens with D7's `[[wikilinks]]` merged in, for every
    # logical line of a body.
    #
    # Lifted out of `App#body_line_tokens`/`App#with_link_tokens`
    # (app_body.cr) when ticket #34 put a cache in front of it. Nothing
    # about the tokenising changed; what changed is that it is now a
    # module of plain functions over an `Array(String)`, with no raylib
    # and no `App` anywhere in it -- which is what lets
    # `ui/spec/body_tokens_spec.cr` assert the whole-buffer contract
    # directly and `ui/bench/body_frame_bench.cr` time *this code*
    # rather than a copy of it that could drift from it.
    #
    # `markdown.cr` next door and `Todotxt` are the standing precedent
    # for the shape: the parse half is raylib-free and separately
    # testable, and the part that knows what a pixel is stays in the
    # renderer.
    module BodyTokens
      alias Token = RaylibWidgets::SyntaxHighlighter::Token

      # "This line has no tokens", allocated once (#321). The prose walk
      # hands it to `#with_link_tokens`, which returns it unchanged for
      # a line with no link in it -- so a thousand-line plain note costs
      # one array rather than a thousand empty ones. Safe to share only
      # because every consumer of a line's tokens reads them;
      # `#with_link_tokens` itself copies before adding anything.
      private NO_TOKENS = [] of Token

      # Tokens for every *logical* body line, in order.
      #
      # Computed for the whole buffer rather than only the visible rows,
      # and per logical line rather than per wrapped segment, because
      # both shortcuts are wrong for the same reason: a fenced code
      # block's state is carried between lines, so a run starting above
      # the scroll window still decides how the visible lines are
      # coloured, and a token that straddles a soft-wrap boundary only
      # exists if the tokenizer sees the unbroken line.
      #
      # That is the half of ticket #34 that is **not** a bug and must
      # not be "fixed" by virtualising it. What the ticket is about is
      # doing this sixty times a second to a buffer that has not
      # changed, which is the caller's problem (`BodyMemo`), not this
      # function's.
      #
      # **A line *inside* a fence is tokenized as code** (ticket #157),
      # which is the one place this function does not simply forward
      # `SyntaxHighlighter.tokenize`'s answer. `#tokenize` emits one
      # whole-line `:code` token in there and stops, so the block was
      # flat `Palette.code` green while you typed in it and
      # blue/maroon/grey the moment you pressed Escape -- the reading
      # view has run
      # `tokenize_code` over every such line since ticket #85. The state
      # needed to tell the two apart was already here: `Result
      # #in_code_block`, threaded for the reason the paragraph above
      # gives.
      #
      # **So is a line inside an *indented* block** (ticket #161), and
      # for the same reason one construct over: cmark reports a
      # four-space block as a code block exactly as it reports a fence,
      # so the reading view has been running `tokenize_code` over both
      # since #85 while this side had no rule for the second one at all.
      # `Result#indented_code` is the lexer's answer to where those
      # blocks are, and the arm below treats it as the fence arm treats
      # its own. What it deliberately does not do is colour every
      # indented line: the lexer only claims the ones it can prove, so
      # an indented line inside a list item stays prose here because the
      # reading view draws it as prose.
      #
      # **Every fence is highlighted, tagged or not, and its tag picks
      # the rules — both halves read off the reading view rather than
      # chosen here.**
      #
      # This paragraph used to say the opposite of its second half, and
      # correctly at the time: `app_markdown.cr`'s code-block branch
      # deliberately did not consult `Markdown.code_language(node)`,
      # there was one language-less tokenizer, and ```` ```crystal ````,
      # ```` ```sql ```` and a bare ```` ``` ```` were all coloured
      # identically. It closed by saying that if a per-language pass ever
      # landed it would plug into `#code_language` and this side would
      # follow rather than decide separately. Ticket #160 is that pass,
      # and this is that following.
      #
      # So the rule that survives is the one that mattered: **whatever
      # the answer, it has to be the same answer in both views.** A fence
      # with no tag, and a fence with a tag nothing recognises, still
      # light up — `SyntaxHighlighter.language` resolves both to `SHARED`,
      # which is the language-less rule set this file used to describe.
      # A `sql` fence gets SQL's `--` comments in the editor because it
      # gets them in the reading view.
      #
      # The two views reach that answer through different scanners and
      # that is deliberate, not drift: the reading view has cmark's
      # `fence_info`, this side has `SyntaxHighlighter.fence_language`
      # off the fence *line*, because a buffer being typed into has no
      # parse tree. Both hand what they found to the same `#language`,
      # so there is one table and one normalisation — the shape #156's
      # two URL scanners established, for the same reason.
      # **`code_language` is ticket #160's other half: a note that *is*
      # a source file.**
      #
      # A code note is a note whose entire body is one fenced block --
      # that framing is the whole design, because it means there is no
      # new rendering path here. The lines are tokenised by exactly the
      # `#code_tokens` the inside of a fence already goes through; what
      # changes is only where the language came from, since a code note
      # has no fence line to read a tag off. `App#code_language`
      # resolves `notes.extension` through the same
      # `SyntaxHighlighter.language` a fence tag goes through, so `.cr`
      # and ```` ```crystal ```` reach one profile by construction.
      #
      # `nil` -- every format that is not `"code"` -- used to mean the
      # markdown walk below and now means it only when `markdown` says
      # so; see the paragraph after next.
      #
      # Note what a code note deliberately does *not* get: the fence
      # scan. Its body is code from the first byte, so a line reading
      # ```` ``` ```` in the middle of it is three backticks of source
      # and not a delimiter, and `#` at the start of a line is a comment
      # in three of the five profiles rather than a heading. Running the
      # markdown lexer first and the code lexer inside it would make a
      # Python file's every comment a heading.
      #
      # **`markdown` is ticket #321: a buffer that is not markdown is
      # not walked as markdown.**
      #
      # `code_language` answered the question for one format and left
      # every other one on the markdown walk, so a `todotxt`, `plain` or
      # `richtext` body was tokenised by markdown's grammar in the
      # editing view. That is not an abstract mismatch. A line indented
      # four spaces is a markdown *indented code block*, the arm below
      # hands one to `tokenize_code` under `SHARED`, and `SHARED`'s
      # keyword set is generic English -- `and`, `from`, `if`, `nil`,
      # `not`, `with`, twenty-odd of them. So an indented todo.txt task
      # reading "Ask Paul which version this lands in" drew three
      # ordinary words in keyword blue, and only on the indented lines,
      # which is what made it read as a rendering glitch rather than as
      # a walk. Indentation in a todo.txt body is the one place leading
      # whitespace is load-bearing -- `Layout#indent` keeps it byte for
      # byte (#255) -- which is precisely the format the markdown walk
      # reinterpreted as source code.
      #
      # The prose walk is `#with_link_tokens` and nothing else, and both
      # halves of that are borrowed rather than decided here.
      # `Burl::HtmlExport#render_body` has made the identical call since
      # it was written: **only `"markdown"` goes through cmark, every
      # other format is a `<pre>` of its own source, and wikilinks are
      # resolved in every format** because `WikiLinks` reads bodies
      # without caring what format they are. This is that rule in the
      # editing view. A `[[link]]` and a bare URL stay `:link` in a
      # todo.txt note for the reason they are links in the export and in
      # the `links` table; a `*` in one is an asterisk.
      #
      # It is a `Bool` and not the format string on purpose. Which
      # formats exist is `Burl::Note::FORMATS`' business and which of
      # them the app draws structurally is `app_body.cr`'s; what this
      # module needs to know is the one thing it can act on -- does this
      # buffer follow markdown's grammar. That also keeps the default
      # honest: `true` is the walk every existing caller already got.
      #
      # A code note takes the arm above whatever `markdown` says, since
      # the two cannot both be true of one buffer and the caller passes
      # `false` for `"code"` as for every other non-markdown format.
      # Everything the markdown walk below threads from one line to the
      # next, as one value: a line's tokens are a function of its text and
      # this, and of nothing else. The language is compared by name -- a
      # `Language` record holds a keyword `Set`, which is too dear to hash
      # once per line, and `#language` maps a name to one profile.
      struct MarkdownState
        getter in_code_block : Bool, after_paragraph : Bool,
          container : RaylibWidgets::SyntaxHighlighter::Container,
          language : RaylibWidgets::SyntaxHighlighter::Language,
          open : RaylibWidgets::SyntaxHighlighter::Delimiter?,
          recipe : Bool

        def initialize(@in_code_block, @after_paragraph, @container, @language, @open, @recipe)
        end

        # By name, which is sound only because every `Language` is a constant
        # in syntax_highlighter.cr with a name of its own (burl-support's
        # break pass). If profiles ever become user-defined, two could share
        # a name, and this key would need the profile's identity instead.
        def_equals_and_hash in_code_block, after_paragraph, container, language.name, open, recipe
      end

      # Plan 1509: each line's tokens from the last walk, keyed by the line's
      # TEXT and the state it was entered with, with the state it left.
      # Typing changed one line, and every other line hit, so a keystroke
      # re-tokenises one line instead of all of them -- 10% of a typing
      # frame on a 594-line note was this walk redone from the top.
      #
      # Keyed on text and state, never on identity, so it cannot answer for
      # a line it has not seen in exactly that state. The cross-line cases
      # (typing "```" re-reads every line below as code; a paragraph above
      # turns "---" into an underline) need nothing extra: every line below
      # such an edit enters with a different state, misses, and is walked
      # again until the state it enters with matches the old one, and from
      # there on it hits. The walk with a cache and the walk without one
      # are therefore the same function, which is what the spec asserts.
      #
      # It holds only the last walk's lines, so it is as big as the note.
      # One per buffer, and only the walk that made it may use it: the
      # scope (markdown, or code in one language) is checked on every call
      # and a different one starts it empty.
      class LineCache
        alias Entry = {Array(Token), MarkdownState}
        alias CodeEntry = {Array(Token), RaylibWidgets::SyntaxHighlighter::Delimiter?}

        @scope : {Bool, String?}? = nil
        @markdown = {} of {String, MarkdownState} => Entry
        @code = {} of {String, RaylibWidgets::SyntaxHighlighter::Delimiter?} => CodeEntry
        @next_markdown = {} of {String, MarkdownState} => Entry
        @next_code = {} of {String, RaylibWidgets::SyntaxHighlighter::Delimiter?} => CodeEntry

        # How many lines the last walk took from the cache, and how many it
        # walked: for the spec, and for a reader asking whether it hit.
        getter hits = 0
        getter misses = 0

        # Called by `#for_lines` before a walk.
        protected def begin(markdown : Bool, language : String?) : Nil
          scope = {markdown, language}
          unless @scope == scope
            @markdown.clear
            @code.clear
            @scope = scope
          end
          @next_markdown = {} of {String, MarkdownState} => Entry
          @next_code = {} of {String, RaylibWidgets::SyntaxHighlighter::Delimiter?} => CodeEntry
          @hits = 0
          @misses = 0
        end

        # Called by `#for_lines` after one: what this walk saw replaces what
        # the last one did, so a line deleted from the note is dropped.
        protected def finish : Nil
          @markdown = @next_markdown
          @code = @next_code
        end

        protected def markdown(line : String, state : MarkdownState, & : -> Entry) : Entry
          key = {line, state}
          entry = @markdown[key]?
          if entry
            @hits += 1
          else
            @misses += 1
            entry = yield
          end
          @next_markdown[key] = entry
        end

        protected def code(line : String, open : RaylibWidgets::SyntaxHighlighter::Delimiter?, & : -> CodeEntry) : CodeEntry
          key = {line, open}
          entry = @code[key]?
          if entry
            @hits += 1
          else
            @misses += 1
            entry = yield
          end
          @next_code[key] = entry
        end
      end

      def self.for_lines(lines : Array(String),
                         code_language : RaylibWidgets::SyntaxHighlighter::Language? = nil,
                         markdown : Bool = true,
                         cache : LineCache? = nil) : Array(Array(Token))
        # Built into an explicitly typed array rather than with `map`,
        # and not for style: this is an early return out of a method the
        # compiler is still inferring, and `map`'s block there comes back
        # as "can't infer block return type" -- an error that names
        # neither the method nor the type actually involved. Stating
        # `Array(Array(Token))` once removes the question. The markdown
        # walk below keeps its `map`, where there is no early return to
        # confuse it.
        if language = code_language
          coded = Array(Array(Token)).new(lines.size)
          # A code note is the one buffer where a block comment can span
          # the *whole* body, so this is the loop #165's state matters
          # most in: without it a `.c` note's file header is grey for one
          # line and plain for the next eight.
          open = nil.as(RaylibWidgets::SyntaxHighlighter::Delimiter?)
          cache.try(&.begin(false, language.name))
          lines.each do |line|
            entry = if c = cache
                      c.code(line, open) { code_step(line, language, open) }
                    else
                      code_step(line, language, open)
                    end
            coded << entry[0]
            open = entry[1]
          end
          cache.try(&.finish)
          return coded
        end
        # The prose walk (#321). No block state to thread, because
        # there are no blocks: every line is its own text, exactly as
        # `HtmlExport` writes every non-markdown format into a `<pre>`.
        #
        # `NO_TOKENS` is shared across the lines that have no link in
        # them, which is most of them -- `#with_link_tokens` returns its
        # argument untouched when the line holds neither `[[` nor `://`,
        # and `#dup`s it when it does not. Nothing downstream mutates a
        # line's token list (`App#token_runs` and `Spell.misspelled`
        # both only read), and `app_body.cr` already hands one shared
        # empty array to several lines for the same reason.
        unless markdown
          return lines.map { |line| with_link_tokens(line, NO_TOKENS) }
        end
        in_code_block = false
        # #157's other half: `---` under a paragraph is a setext h2
        # underline and everywhere else it is a thematic break, so the
        # lexer needs to be told what was above the line as well as what
        # block it is in. Same shape as `in_code_block` and threaded in
        # the same loop; `SyntaxHighlighter::Result` documents which
        # lines set it.
        after_paragraph = false
        # #161's half, and the third flag threaded for the third reason:
        # four spaces is an indented code block at the top level and the
        # hanging indent of a list item inside one, so the lexer needs
        # to be told whether a container is still open above the line.
        # `SyntaxHighlighter::Container` documents how much of that it
        # is willing to know and what it therefore refuses to decide.
        container = RaylibWidgets::SyntaxHighlighter::Container::None
        # The profile the *open* fence's tag resolved to (ticket #160).
        # Threaded like the two flags above and for the same reason: the
        # tag is on a line the tokenizer has already walked past by the
        # time its contents arrive. Resolved once at the opening fence
        # rather than per line, since `#language` normalises a string on
        # every call and every line of a block is in the same language by
        # definition.
        language = RaylibWidgets::SyntaxHighlighter::SHARED
        # The block comment or multi-line string still open inside the
        # fence (ticket #165). A fourth thing threaded through this one
        # loop, and the one that is *not* on `Result`: it belongs to the
        # language inside the fence rather than to the markdown around
        # it, which is why `SyntaxHighlighter` gives it a `CodeResult` of
        # its own.
        open = nil.as(RaylibWidgets::SyntaxHighlighter::Delimiter?)
        recipe = false
        # Plan 1509: each line through `#markdown_step`, the walk's body as
        # a function of the line and the state it enters with, so a
        # `LineCache` can answer for a line it has seen in that state.
        cache.try(&.begin(true, nil))
        walked = lines.map do |line|
          state = MarkdownState.new(in_code_block, after_paragraph, container, language, open, recipe)
          entry = if c = cache
                    c.markdown(line, state) { markdown_step(line, state) }
                  else
                    markdown_step(line, state)
                  end
          left = entry[1]
          in_code_block = left.in_code_block
          after_paragraph = left.after_paragraph
          container = left.container
          language = left.language
          open = left.open
          recipe = left.recipe
          entry[0]
        end
        cache.try(&.finish)
        walked
      end

      # One line of a code note: its tokens, links included, and the
      # delimiter it leaves open (`#for_lines`' code arm).
      private def self.code_step(line : String,
                                 language : RaylibWidgets::SyntaxHighlighter::Language,
                                 open : RaylibWidgets::SyntaxHighlighter::Delimiter?) : LineCache::CodeEntry
        code = code_tokens(line, language, open)
        {with_link_tokens(line, code.tokens), code.open}
      end

      # One line of the markdown walk, entered in `state`: its tokens, links
      # included, and the state it leaves for the next line. The body of the
      # loop `#for_lines` used to run inline, moved here unchanged.
      private def self.markdown_step(line : String, state : MarkdownState) : LineCache::Entry
        in_code_block = state.in_code_block
        after_paragraph = state.after_paragraph
        container = state.container
        language = state.language
        open = state.open
        recipe = state.recipe
        was_inside = in_code_block
        result = RaylibWidgets::SyntaxHighlighter.tokenize(line, in_code_block, after_paragraph, container)
        in_code_block = result.in_code_block
        after_paragraph = result.paragraph
        container = result.container
        # An opening fence -- not inside a block before, inside one
        # after. A *closing* fence takes the other arm and leaves the
        # profile alone; nothing reads it again until the next opener
        # overwrites it, so there is no stale value to clear.
        #
        # `open` *is* cleared here, and it is the one piece of this
        # state that has to be: a fence whose `/*` never closed must
        # not colour the next fence, and there is no closing event to
        # clear it on. A new block starts outside every delimiter by
        # definition, so the opener is exactly where it is known.
        if !was_inside && in_code_block
          language = RaylibWidgets::SyntaxHighlighter.language(
            RaylibWidgets::SyntaxHighlighter.fence_language(line))
          open = nil
          recipe = recipe_opener?(line)
        end
        # Both halves: `was_inside` alone would catch the *closing*
        # fence, which belongs to the block and stays one `:code` run,
        # exactly as the opening one does.
        tokens = if was_inside && in_code_block && recipe
                   step_tokens(line)
                 elsif was_inside && in_code_block
                   code = code_tokens(line, language, open)
                   open = code.open
                   code.tokens
                 elsif result.indented_code
                   # An indented code block (ticket #161), through the
                   # same `#code_tokens` a fence's contents go through
                   # and for the same reason: the reading view runs
                   # `tokenize_code` over *every* cmark code block,
                   # fenced or not, so a block coloured flat green
                   # here would be #157's bug again one construct
                   # over.
                   #
                   # `SHARED` because an indented block has no tag to
                   # read — which is exactly what the reading view
                   # does with it: `Markdown.code_language` answers
                   # nil for a block with no fence info, and
                   # `#language` turns that into `SHARED`. One table,
                   # one normalisation, two views.
                   #
                   # No delimiter threaded, and that is a claim about
                   # `SHARED` rather than an omission: it declares no
                   # `blocks`, so `tokenize_code` cannot leave one
                   # open and there is nothing for the next line to
                   # carry. A `blocks` entry on `SHARED` would need
                   # this arm to thread `open` the way the fence arm
                   # above does — and would need it *per block*, since
                   # cmark keeps an interior blank line inside an
                   # indented block while the lexer restarts at one.
                   code_tokens(line, RaylibWidgets::SyntaxHighlighter::SHARED, nil).tokens
                 else
                   result.tokens
                 end
        {with_link_tokens(line, tokens),
         MarkdownState.new(in_code_block, after_paragraph, container, language, open, recipe)}
      end

      # Whether a fence that opens on `line` holds a recipe, for both views,
      # as `BurlRecipe::Fences` decides it for the linter.
      def self.recipe_opener?(line : String) : Bool
        line.strip == BurlRecipe::Fences::RECIPE_OPENER
      end

      # A line of a recipe fence: the links a recipe note's line has, and
      # `:step` for the rest, which has the text ink (note 2905, choice C).
      # A recipe note leaves the rest without a token. A fence cannot, since
      # the spell check reads a column of a markdown note with no token as
      # prose.
      private def self.step_tokens(line : String) : Array(Token)
        tokens = [] of Token
        at = 0
        with_link_tokens(line, NO_TOKENS).each do |link|
          tokens << Token.new(at, link.start_col, :step) if link.start_col > at
          tokens << link
          at = link.end_col
        end
        tokens << Token.new(at, line.size, :step) if at < line.size
        tokens
      end

      # One line inside a fence, as `tokenize_code`'s spans with the gaps
      # between them filled in as `:code` (ticket #157).
      #
      # The filling is not decoration. `App#token_runs` fills a gap with
      # `:plain`, which is `Palette.text` grey, so a bare `[:keyword]`
      # token would leave the rest of `def greet` in body-text grey
      # instead of
      # `Palette.code` green -- and green is what the reading view leaves
      # there (`app_markdown.cr#code_spans` uses `Palette.code` as the base
      # and `|| Palette.code` as its fallback, for the same reason). Tiling
      # the line here says it once, in the tokens, rather than teaching
      # the draw loop that a gap sometimes means something else.
      #
      # Complete coverage also keeps `#with_link_tokens`' rule intact
      # without it having to know about any of this: its comment records
      # that "a line inside a fence [is] one `:code` token each", and
      # that a `[[link]]` overlapping an existing token is dropped. A
      # non-empty line in here is still covered end to end, so a
      # wikilink or a URL written inside a fence is still dropped rather
      # than coloured -- which is what `app_markdown.cr` does too, where
      # a fenced `[[like this]]` is drawn verbatim and is not clickable.
      #
      # `language` is the profile the block's opening fence resolved to
      # (ticket #160), passed in for the reason `#code_spans` next door
      # in `app_markdown.cr` takes it too: this is per line, a tag is per
      # block, and the caller is the one walking the fences.
      #
      # `open` is the delimiter the *previous* line left unclosed
      # (ticket #165) and is threaded straight through — the tiling
      # below neither reads it nor changes it, since a line inside a
      # block comment comes back as one token covering the whole line
      # and the gap-filling has nothing to fill. It is handed back in
      # the `CodeResult` rather than dropped because this is the only
      # place the caller's loop can get it from.
      #
      # An empty line still returns no tokens at all, and now has to say
      # so without losing the state: an empty line in the middle of a
      # `/* */` keeps the block open, and returning `[] of Token` alone
      # would end it.
      private def self.code_tokens(line : String,
                                   language : RaylibWidgets::SyntaxHighlighter::Language,
                                   open : RaylibWidgets::SyntaxHighlighter::Delimiter?) : RaylibWidgets::SyntaxHighlighter::CodeResult
        return RaylibWidgets::SyntaxHighlighter::CodeResult.new([] of Token, open) if line.empty?
        result = RaylibWidgets::SyntaxHighlighter.tokenize_code(line, language, open)
        inner = result.tokens
        return RaylibWidgets::SyntaxHighlighter::CodeResult.new(
          [Token.new(0, line.size, :code)], result.open) if inner.empty?
        tokens = [] of Token
        at = 0
        inner.each do |token|
          tokens << Token.new(at, token.start_col, :code) if token.start_col > at
          tokens << token
          at = token.end_col
        end
        tokens << Token.new(at, line.size, :code) if at < line.size
        RaylibWidgets::SyntaxHighlighter::CodeResult.new(tokens, result.open)
      end

      # D7's `[[...]]`, merged into the markdown tokens as a `:link`
      # kind (ticket #1).
      #
      # Merged rather than tokenized by `SyntaxHighlighter` itself, and
      # that placement is the whole point: `Burl::WikiLinks` is the one
      # scanner that decides where a link starts and ends, and it is
      # already what writes the `links` rows and what Ctrl+Enter
      # follows. A second implementation of the same rule inside the
      # widget shard -- which cannot depend on `burl-backend` -- is
      # exactly the drift this avoids: a highlighter that disagreed
      # would colour text that never became a link, or leave a real one
      # black.
      #
      # Per line is safe precisely because `WikiLinks` refuses to let a
      # link span a newline; the two agree by construction rather than
      # by coincidence. That is also what keeps the cache in front of
      # this honest: the memo is keyed on the buffer's *lines*, and a
      # rule that could see across a newline would make "this line is
      # unchanged" a weaker statement than "this line's tokens are
      # unchanged".
      #
      # A link overlapping an existing token is dropped rather than
      # splitting it. That keeps `App#token_runs`' contract
      # (non-overlapping, ascending) trivially true, and gives the right
      # answer for every case that actually produces an overlap -- and
      # they are all whole-line or whole-span tokens: a fence line is one
      # `:code`, a heading is one `:heading`, and a code span is one
      # `:code`. In all three the brackets are part of something whose
      # colour says more than the link's would.
      #
      # A line *inside* a fence used to be a fourth entry on that list
      # and is now several tokens rather than one (`#code_tokens`,
      # ticket #157) -- and it belongs on the list anyway, because those
      # tokens *tile* the line. A `[[link]]` in there still overlaps one
      # of them whatever it spans, so it is still dropped, and the rule
      # this comment states did not have to change to keep it that way.
      # An `http`/`https` URL is merged in as the same `:link` kind
      # (ticket #156), and deliberately the *same* kind rather than a
      # `:url` of its own.
      #
      # Two reasons, and the second is the one that matters. A new kind
      # would need a colour in `App::TOKEN_COLORS`, and the honest
      # colour for it is the one `:link` already has -- burl has exactly
      # one thing to say about both, which is "this is text that names
      # somewhere else, and clicking it goes there". And `App`'s draw
      # loop keys its whole record-and-follow path off `kind == :link`;
      # a second kind would fork that into two arms that must stay
      # identical, which is the shape this file's neighbours refuse in
      # the same words.
      #
      # Wikilinks are extracted **first** and URLs are dropped where they
      # overlap one, on the same rule the markdown tokens already impose
      # here. That is what makes `[[see https://x.test]]` one wikilink
      # rather than a wikilink with a hole in it -- and it is the same
      # precedence `App#source_link_at` resolves a click by, so the
      # colour and the hit test agree by construction rather than by
      # coincidence.
      def self.with_link_tokens(line : String, tokens : Array(Token)) : Array(Token)
        has_wiki = line.includes?(Burl::WikiLinks::OPEN)
        has_url = line.includes?("://")
        return tokens unless has_wiki || has_url
        merged = tokens.dup
        if has_wiki
          Burl::WikiLinks.extract(line).each do |ref|
            overlaps = tokens.any? { |t| ref.start < t.end_col && t.start_col < ref.end_index }
            next if overlaps
            merged << Token.new(ref.start, ref.end_index, :link)
          end
        end
        if has_url
          ExternalLinks.extract(line).each do |ref|
            # Checked against `merged`, not `tokens`: the wikilinks just
            # added are what a URL inside one has to lose to, and they
            # are not in `tokens`.
            overlaps = merged.any? { |t| ref.start < t.end_col && t.start_col < ref.end_index }
            next if overlaps
            merged << Token.new(ref.start, ref.end_index, :link)
          end
        end
        merged.sort_by!(&.start_col)
      end

      # `tokens` with every `:link` token that begins one column after a
      # column in `bangs` widened back over it -- the `!` of an embed, which
      # the drawn text cannot recognise on its own (see
      # `BodyDisplay.embed_bangs`). A token that does not start there is
      # untouched, so a `!` of prose beside an ordinary link stays prose.
      def self.widen_links(tokens : Array(Token), bangs : Array(Int32)) : Array(Token)
        return tokens if bangs.empty?
        tokens.map do |t|
          t.kind == :link && bangs.includes?(t.start_col - 1) ? t.copy_with(start_col: t.start_col - 1) : t
        end
      end
    end
  end
end
