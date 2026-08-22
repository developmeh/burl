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
    # `markdown.cr`/`todotxt.cr` next door are the standing precedent
    # for the shape: the parse half is raylib-free and separately
    # testable, and the part that knows what a pixel is stays in the
    # renderer.
    module BodyTokens
      alias Token = RaylibWidgets::SyntaxHighlighter::Token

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
      # flat `MD_CODE` green while you typed in it and blue/maroon/grey
      # the moment you pressed Escape -- the reading view has run
      # `tokenize_code` over every such line since ticket #85. The state
      # needed to tell the two apart was already here: `Result
      # #in_code_block`, threaded for the reason the paragraph above
      # gives.
      #
      # **Every fence is highlighted, tagged or not, and that rule is
      # read off the reading view rather than chosen here.**
      # `app_markdown.cr`'s code-block branch says at length that
      # `Markdown.code_language(node)` is deliberately not consulted --
      # there is one language-less tokenizer, so ```` ```crystal ````,
      # ```` ```sql ```` and a bare ```` ``` ```` are all coloured by the
      # same rules. Asking "should a language-less fence light up while
      # somebody types into it?" independently over here is how the two
      # views drift apart again: whatever the answer, it has to be the
      # *same* answer, and the reading view already shipped one. If a
      # per-language pass ever lands, it plugs into `#code_language` and
      # this side follows it rather than deciding separately.
      def self.for_lines(lines : Array(String)) : Array(Array(Token))
        in_code_block = false
        # #157's other half: `---` under a paragraph is a setext h2
        # underline and everywhere else it is a thematic break, so the
        # lexer needs to be told what was above the line as well as what
        # block it is in. Same shape as `in_code_block` and threaded in
        # the same loop; `SyntaxHighlighter::Result` documents which
        # lines set it.
        after_paragraph = false
        lines.map do |line|
          was_inside = in_code_block
          result = RaylibWidgets::SyntaxHighlighter.tokenize(line, in_code_block, after_paragraph)
          in_code_block = result.in_code_block
          after_paragraph = result.paragraph
          # Both halves: `was_inside` alone would catch the *closing*
          # fence, which belongs to the block and stays one `:code` run,
          # exactly as the opening one does.
          tokens = was_inside && in_code_block ? code_tokens(line) : result.tokens
          with_link_tokens(line, tokens)
        end
      end

      # One line inside a fence, as `tokenize_code`'s spans with the gaps
      # between them filled in as `:code` (ticket #157).
      #
      # The filling is not decoration. `App#token_runs` fills a gap with
      # `:plain`, which is `MD_TEXT` grey, so a bare `[:keyword]` token
      # would leave the rest of `def greet` in body-text grey instead of
      # `MD_CODE` green -- and green is what the reading view leaves
      # there (`app_markdown.cr#code_spans` uses `MD_CODE` as the base
      # and `|| MD_CODE` as its fallback, for the same reason). Tiling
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
      private def self.code_tokens(line : String) : Array(Token)
        return [] of Token if line.empty?
        inner = RaylibWidgets::SyntaxHighlighter.tokenize_code(line)
        return [Token.new(0, line.size, :code)] if inner.empty?
        tokens = [] of Token
        at = 0
        inner.each do |token|
          tokens << Token.new(at, token.start_col, :code) if token.start_col > at
          tokens << token
          at = token.end_col
        end
        tokens << Token.new(at, line.size, :code) if at < line.size
        tokens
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
    end
  end
end
