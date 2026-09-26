require "burl-backend/burl"
require "./attachment_refs"
require "./platform"

module Burl
  module UI
    # Bare `http`/`https` URLs in a run of text: the source view's half
    # of ticket #156, and `Burl::WikiLinks`' opposite number.
    #
    # ## Why there are two scanners and not one
    #
    # burl draws a note body two ways, and only one of them has a parser.
    #
    #   - The **structural** view is cmark's output. A URL there is a
    #     `link` node with a destination, found by the same GFM parser
    #     GitHub uses -- including the autolink extension, so
    #     `<https://example.com>` and a bare `https://example.com` both
    #     arrive as `link` nodes with no help from anything here
    #     (verified against `cmark-gfm -e autolink -t xml`, not assumed).
    #     `App#append_inline` reads the destination straight off the node.
    #   - The **source** view is the raw characters, tokenised a line at
    #     a time by `RaylibWidgets::SyntaxHighlighter`, which has never
    #     heard of a URL. That is what this module is for.
    #
    # So the drift risk `BodyTokens#with_link_tokens` warns about --
    # "a highlighter that disagreed would colour text that never became a
    # link" -- is *structurally different* here from the wikilink case,
    # and worth being honest about. `Burl::WikiLinks` is the one scanner
    # for `[[...]]` because both views can use it. For a URL the two
    # views genuinely have two sources, cmark's and this one, and they
    # can disagree at the edges (cmark's autolink extension has its own
    # trailing-punctuation rules, and `[text](url)` gives cmark a
    # destination this scanner sees as a bare URL inside parentheses).
    #
    # What makes that acceptable rather than the same bug: **neither
    # answer is authoritative over the other, because each one only ever
    # describes the view it is drawn in.** A disagreement means the same
    # characters are followable in one view and not the other -- a
    # cosmetic inconsistency the user can see and act on -- not a link
    # drawn over text that never became one, and not a click resolving
    # against geometry it did not produce. Both funnel into the same
    # `Platform.open_url`, so the *security* answer has exactly one
    # implementation regardless.
    #
    # ## What counts
    #
    #     https://example.com/a          -> the whole run
    #     see http://x.test, then        -> "http://x.test" (comma trimmed)
    #     [t](https://z.io)              -> "https://z.io"  (paren trimmed)
    #     (see https://z.io/a(b))        -> "https://z.io/a(b)" then the outer ")"
    #     xhttps://nope                  -> nothing: a scheme must start a word
    #
    # Only the schemes `Platform::LINK_SCHEMES` names are looked for at
    # all, so `file:` and `javascript:` are not *found and rejected*,
    # they are simply not syntax here. The opener's allowlist still
    # lives in `Platform` and is still what the opener asks, because the
    # *other* producer (cmark) can and does hand back a `javascript:`
    # destination.
    #
    # **`LINK_SCHEMES` is not `URL_SCHEMES`, and since #458 that
    # difference is load-bearing.** This module used to read the
    # opener's allowlist directly, which was correct only while every
    # scheme burl could draw was also one it could launch. `burl://` is
    # neither: it is found here so a reference pasted into a note is
    # clickable, and it never reaches `#open_url` because burl resolves
    # it itself (`App#follow_burl_link!`). A `Ref` this returns is
    # therefore no longer guaranteed to be launchable -- the caller
    # routes on the scheme, and `#follow_external_link_at?` is where
    # that decision is written down.
    module ExternalLinks
      # Where a URL run sits in the text it was scanned from.
      #
      # `start`/`size` are in **characters**, not bytes, matching
      # `WikiLinks::Ref` exactly -- they get compared against caret
      # positions and click offsets, and `TextEditor` counts characters.
      #
      # `start` defaults to -1 and `size` to 0 for the structural view's
      # links, which have no source offsets to give: burl's `Markdown::Node`
      # is a snapshot with no positions in it (ticket #37 froze it that
      # way on purpose), so a cmark-derived link knows its destination and
      # nothing about where in the body it was typed. Nothing asks: the
      # structural view hit-tests laid-out spans, not offsets. A sentinel
      # rather than a nilable pair so that the one record serves both
      # producers without every reader unwrapping two `Int32?`s it does
      # not use.
      record Ref, url : String, start : Int32 = -1, size : Int32 = 0 do
        # Character index one past the last character of the run -- the
        # half-open end, the same boundary `WikiLinks::Ref#end_index`
        # names.
        def end_index : Int32
          start + size
        end

        # Is `pos` *inside* this run? Half-open, which is the question a
        # **click** asks -- the same split `WikiLinks::Ref#covers?`
        # documents, and for the same reason.
        def on?(pos : Int32) : Bool
          pos >= start && pos < end_index
        end

        # Is `pos` on or immediately after this run? Inclusive, which is
        # the question the **caret** asks: a caret sitting just past the
        # last character of a URL is still visually on it, and Ctrl+Enter
        # there should follow, exactly as it does at the end of a
        # `[[wikilink]]`.
        def at?(pos : Int32) : Bool
          pos >= start && pos <= end_index
        end
      end

      # Every URL in `text`, in order.
      #
      # Deliberately given whole lines by its callers rather than whole
      # buffers, and it is safe either way: a URL cannot contain
      # whitespace, so it cannot span a newline, which is the same
      # property that lets `BodyTokens` cache per line.
      def self.extract(text : String) : Array(Ref)
        refs = [] of Ref
        return refs unless text.includes?("://")
        chars = text.chars
        i = 0
        while i < chars.size
          unless boundary?(chars, i) && (scheme = scheme_at?(chars, i))
            i += 1
            next
          end
          stop = run_end(chars, i + scheme + 3)
          # `https://` with nothing after it is not a link, the same call
          # `Platform.openable_url?` makes about a host-less URL -- made
          # here too so that a bare scheme is not even coloured.
          if stop > i + scheme + 3
            refs << Ref.new(text[i, stop - i], i, stop - i)
            i = stop
            next
          end
          i += 1
        end
        refs
      end

      # The URL under character offset `pos`, or nil. What a **click**
      # resolves through -- half-open, see `Ref#on?`.
      def self.on(text : String, pos : Int32) : Ref?
        extract(text).find(&.on?(pos))
      end

      # The URL the **caret** is in, or nil. Inclusive of the far end --
      # see `Ref#at?`. `WikiLinks.at`'s opposite number, and what
      # `App#follow_link_at_caret!` asks after that one says no.
      def self.at(text : String, pos : Int32) : Ref?
        extract(text).find(&.at?(pos))
      end

      # The links inside one cmark text node of the **reading** view, in
      # order: every `[[wikilink]]`, and every bare `burl://` address
      # (#520). What `App#append_text_with_links` splits a text node by.
      #
      # **Only `burl://` among the URL schemes**, because the others
      # never reach a text node: cmark's autolink extension turns a bare
      # `https://` into a `link` node first, and `#append_link` draws it.
      # It knows `www.`, `http`, `https` and `ftp` and nothing else, so a
      # bare `burl://` arrived as plain text and was drawn grey and
      # unclickable in the reading view -- while the editing view, which
      # scans with `.extract`, drew the same characters blue. Scanning
      # `http` here too would give the two producers of that view a
      # second chance to disagree about one run.
      #
      # A URL overlapping a wikilink loses to it, the precedence
      # `BodyTokens.with_link_tokens` gives the editing view, so
      # `[[see burl://note/x]]` is one wikilink in both.
      def self.reading_view_refs(text : String) : Array(Burl::WikiLinks::Ref | Ref)
        wiki = Burl::WikiLinks.extract(text)
        refs = wiki.map(&.as(Burl::WikiLinks::Ref | Ref))
        return refs unless text.includes?("://")
        extract(text).each do |url|
          next unless url.url.downcase.starts_with?("#{Platform::NOTE_SCHEME}://")
          next if wiki.any? { |w| url.start < w.end_index && w.start < url.end_index }
          refs << url
        end
        refs.sort_by!(&.start)
      end

      # A scheme has to start a word. Without this, `xhttps://y` and
      # `mailto:http://y` both scan as links -- and the second one is the
      # interesting case, because it would take a scheme burl refuses and
      # find an allowed one inside it.
      #
      # "Word" is deliberately alphanumeric-or-`+`/`-`/`.`, the character
      # set a *scheme* is made of (RFC 3986 §3.1), rather than
      # `#word_char?`'s notion: those are exactly the characters that
      # could have been part of a longer scheme name, and everything else
      # -- a space, a `(`, a `[`, a `>`, a quote -- legitimately precedes
      # a URL in prose and in markdown alike.
      #
      # `:` is in the set as well, and it is the one that is not about
      # spelling a scheme. `mailto:http://x.test` has a perfectly good
      # boundary in front of `http` by the rule above, and letting it
      # match would mean taking a scheme burl refuses and finding an
      # allowed one *inside* it -- the exact move a scheme check is
      # supposed to stop. The cost is that `Link:https://x.test` with no
      # space is not found, which is a spelling nobody uses and the safe
      # direction to be wrong in.
      private def self.boundary?(chars : Array(Char), i : Int32) : Bool
        return true if i.zero?
        c = chars[i - 1]
        !(c.ascii_alphanumeric? || c == '+' || c == '-' || c == '.' || c == ':')
      end

      # The length of the scheme starting at `i` (4 for `http`, 5 for
      # `https`) if one of the allowed schemes is followed by `://`
      # there, else nil.
      #
      # Case-insensitive, because a scheme is: `HTTPS://EXAMPLE.COM` is
      # something a person can paste out of a document, and
      # `Platform.openable_url?` accepts it, so refusing to *find* it
      # here would make the two halves disagree about the same string.
      private def self.scheme_at?(chars : Array(Char), i : Int32) : Int32?
        Platform::LINK_SCHEMES.each do |scheme|
          size = scheme.size
          next if i + size + 3 > chars.size
          next unless chars[i + size] == ':' && chars[i + size + 1] == '/' && chars[i + size + 2] == '/'
          matches = true
          size.times do |k|
            unless chars[i + k].downcase == scheme[k]
              matches = false
              break
            end
          end
          return size if matches
        end
        nil
      end

      # Trailing characters a URL almost never really ends with, trimmed
      # off the end of a run.
      #
      # This is the whole of the "where does it stop" problem, and it has
      # no correct answer -- `https://en.wikipedia.org/wiki/Rust_(video_game)`
      # ends in a paren and `(see https://z.io)` does not. GFM's own
      # autolink extension makes the same trade with very nearly this
      # list, which is the reason to copy its shape rather than invent
      # one: the structural view is *drawn* by that extension, so the two
      # views agreeing about ordinary prose is worth more than either
      # being clever.
      TRAILING = ".,:;!?'\"*_~"

      # Where the run starting after the `://` ends.
      #
      # Two rules, in order:
      #
      #   1. **Stop at whitespace, at a control character, or at `<`.**
      #      A URL contains none of the three. `<` is here because
      #      `<https://x>` is markdown's own autolink syntax and the
      #      closing `>` is not part of the address -- so `>` stops it
      #      too.
      #   2. **Then back off** trailing sentence punctuation, and any
      #      closing bracket that was never opened inside the run. The
      #      bracket counting is what keeps
      #      `https://en.wikipedia.org/wiki/Foo_(bar)` whole while
      #      `[t](https://z.io)` gives back `https://z.io` -- the `)` in
      #      the first was opened inside the URL and the `)` in the
      #      second was not.
      private def self.run_end(chars : Array(Char), from : Int32) : Int32
        stop = from
        while stop < chars.size
          c = chars[stop]
          break if c.ascii_whitespace? || c.ascii_control? || c == '<' || c == '>'
          stop += 1
        end
        loop do
          break if stop <= from
          c = chars[stop - 1]
          if TRAILING.includes?(c)
            stop -= 1
          elsif c == ')' || c == ']'
            break unless unbalanced?(chars, from, stop, c)
            stop -= 1
          else
            break
          end
        end
        stop
      end

      # Does the closing bracket at `stop - 1` close something that was
      # opened inside `from...stop`? Counted rather than assumed, because
      # a URL is allowed any number of balanced pairs.
      private def self.unbalanced?(chars : Array(Char), from : Int32, stop : Int32, close : Char) : Bool
        open = close == ')' ? '(' : '['
        depth = 0
        (from...stop).each do |k|
          case chars[k]
          when open  then depth += 1
          when close then depth -= 1
          end
        end
        depth < 0
      end
    end

    # What a body span, a hit test or a follow can point at: a note in
    # this database, or somewhere on the web (ticket #156).
    #
    # **A union, not a second field on `StyledSpan`,** and the choice is
    # worth stating because the ticket asked for it out loud.
    #
    # A span links to exactly one thing. Two nilable fields would make
    # "both at once" representable -- a state nothing could act on and
    # every reader would have to decide about -- and would turn the one
    # question every reader currently asks (`next unless ref = span.link`
    # in `#draw_structured`, `next false unless placed.span.link` in
    # `#structured_link_at`) into two questions joined by an `||`, at
    # four call sites, forever. The union keeps "is this span a link?" a
    # single test and moves the branching to the one place that genuinely
    # differs: `App#follow_body_link_at?`, which has to navigate for one
    # and spawn a process for the other, and which is *supposed* to look
    # like a two-armed decision.
    #
    # The cost is real and is paid where it should be: `#dangling_link?`
    # takes a `WikiLinks::Ref` and callers now have to narrow before
    # asking it. That is the compiler pointing at exactly the places
    # where "does this link resolve" means two different questions, which
    # is the property a second field would have let go unasked.
    # **The third member is #93's attachment reference**, and it is a
    # member rather than a second field for the reason
    # `app_structured_view.cr` gives when it argues the *opposite* way
    # about `action`: `LinkTarget` is where a run points, and a
    # checkbox "does not resolve, cannot dangle, and goes nowhere", so a
    # checkbox is an `action`. An attachment reference answers all three
    # -- it resolves (a destination against the note's attachment list),
    # it can dangle (a destination matching nothing, or a `shortcut`
    # whose external file has moved), and it goes somewhere (the OS
    # handler). The rule was written for the other answer and this case
    # meets it three times, which is why it lives here.
    alias LinkTarget = Burl::WikiLinks::Ref | ExternalLinks::Ref | AttachmentRefs::Ref
  end
end
