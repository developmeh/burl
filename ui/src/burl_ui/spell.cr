require "raylib-widgets/syntax_highlighter"
require "./bundled"

module Burl
  module UI
    # Spellcheck: the raylib-free half (ADR-0022, ticket #113).
    #
    # Two things live here, and they are separable on purpose:
    #
    #   - `Checker`, a binding over libhunspell. Seven C functions, and
    #     one policy: the model word learned words copy their endings
    #     from (`MODEL_WORD`).
    #   - `.words`, which decides *which spans of a line are even prose*.
    #     This is the part with the interesting bugs, and the part
    #     `ui/spec/spell_spec.cr` leans on.
    #
    # No raylib, no `App`, no colours and no pixels, on exactly the terms
    # `markdown.cr` next door and `Todotxt` already set: the half that
    # decides what the text *means* is plain functions with a spec, and
    # only the half that knows what a pixel is lives in the renderer.
    # Where the squiggle is drawn is `app_body.cr`'s business (#114).
    #
    # ## Why hunspell, and why a hand-written binding
    #
    # ADR-0022 has the argument; the short of it is that an English word
    # list without affix rules flags `recompiling` and `note's`, and
    # hunspell's `.aff` file already encodes what it would take to stop
    # that. Verified rather than assumed, against the exact
    # `hunspellDicts.en_US` this flake pins: `recompiling` and `note's`
    # pass, `teh` fails and suggests `the` first.
    #
    # Note what that verification also turned up, because it is the
    # shape of every future surprise here: **the affixes are per word,
    # not per rule.** `burl` is in the dictionary and `burl's` is not —
    # its entry (`burl/DS`) carries no possessive flag, and `note's`
    # passes only because the word list spells it as an entry of its
    # own. So "hunspell handles possessives" is the wrong mental model;
    # "each entry declares which endings it takes" is the right one, and
    # a word that seems like it should pass and does not is usually this
    # rather than a bug here.
    #
    # This is the **first hand-written `lib` binding in burl** — cmark
    # comes through a shard and sqlite through `crystal-sqlite3`. It is
    # seven functions wide and that is the whole reason it is acceptable
    # here rather than as a shard.
    #
    # `pkg_config:` rather than a bare library name, and that is not
    # style: nixpkgs ships `libhunspell-1.7.so` with **no unversioned
    # `libhunspell.so` beside it**, so `@[Link("hunspell")]` does not
    # link at all. `hunspell.pc` is in the dev output and reports
    # `-lhunspell-1.7`, so pkg-config gets it right and keeps getting it
    # right across a version bump. `lib:` stays as the fallback for a
    # build with no pkg-config, and names the versioned library because
    # that is the one that exists.
    module Spell
      alias Token = RaylibWidgets::SyntaxHighlighter::Token

      @[Link(pkg_config: "hunspell", lib: "hunspell-1.7")]
      lib LibHunspell
        type Handle = Void*

        fun create = Hunspell_create(affpath : LibC::Char*, dpath : LibC::Char*) : Handle
        fun destroy = Hunspell_destroy(h : Handle) : Void
        fun spell = Hunspell_spell(h : Handle, word : LibC::Char*) : LibC::Int
        fun suggest = Hunspell_suggest(h : Handle, slst : LibC::Char***, word : LibC::Char*) : LibC::Int
        fun free_list = Hunspell_free_list(h : Handle, slst : LibC::Char***, n : LibC::Int) : Void
        fun add = Hunspell_add(h : Handle, word : LibC::Char*) : LibC::Int
        fun add_with_affix = Hunspell_add_with_affix(h : Handle, word : LibC::Char*, example : LibC::Char*) : LibC::Int
      end

      # The dictionary entry every learned word copies its endings from:
      # a regular noun, so a learned word takes -s and -'s and nothing
      # else (Paul's ruling on #251, 2026-10-30). `desk/SM` in the pinned
      # `hunspellDicts.en_US` (2026.02.25) expands to `desk desks desk's`
      # under `unmunch`. `book/SBJGMD`, the ruling's own example, also
      # gives `booked`, `booking`, `bookings` and `bookable`, and would
      # make every learned word a verb.
      #
      # `S` is the plural rule, so the -s is spelled as English spells
      # it: `-ies` after a consonant and `y`, `-es` after s, x, z or h.
      # A verb or adjective learned gets these noun endings too, and an
      # irregular plural is still flagged; both are the ruling's cost.
      MODEL_WORD = "desk"

      # The dictionary's *base* path — `<dir>/en_US`, with `.aff` and
      # `.dic` appended by `Checker.open`. Baked in at compile time by
      # `ui/flake-module.nix`, on precisely the pattern `Fonts`
      # established and for the same reason: the store path becomes a
      # string literal inside the executable, nix's reference scanner
      # finds it there, and the dictionary therefore cannot be
      # garbage-collected out from under an installed `burl-ui`.
      #
      # `|| ""` because an unset variable makes `env()` expand to `nil`,
      # which would not compile here — so a bare `crystal build` outside
      # nix gets an empty string and `default_path` answers nil, which
      # `Checker.open` turns into "no spellcheck", not a crash.
      COMPILED_IN_PATH = {{ env("BURL_UI_DICT_PATH") || "" }}

      # Runtime override first, then a dictionary shipped beside the
      # executable (`Bundled`, plan 282 slice A), then the compile-time
      # default, then nothing — the same order, and the same deliberate
      # name-sharing between the build-time and runtime variable, that
      # `Fonts.default_path` uses. Pointing this at `de_DE` is how a
      # different language gets tried before #117 makes it a setting.
      def self.default_path : String?
        ENV["BURL_UI_DICT_PATH"]?.presence || bundled_path || COMPILED_IN_PATH.presence
      end

      # `<dir>/en_US` when both halves of the dictionary are shipped beside
      # the executable, or nil.
      def self.bundled_path : String?
        return nil unless Bundled.file("hunspell", "en_US.aff")
        return nil unless dic = Bundled.file("hunspell", "en_US.dic")
        dic.rchop(".dic")
      end

      # A prose word of one line: `[start_col, end_col)` in **characters**,
      # matching `SyntaxHighlighter::Token` and `TextEditor::Pos#col`.
      # Byte offsets would be wrong for the same reason they are wrong
      # there, and wrong invisibly until somebody writes an accent.
      record Word, start_col : Int32, end_col : Int32, text : String

      # Token kinds whose columns are not prose and are never checked.
      #
      # `:code` covers both a line inside a fenced block and an inline
      # `code span`; `:link` is the `[[wikilink]]` `body_tokens.cr`
      # merges in, whose target is a note title rather than a sentence.
      # `:comment`, `:string` and `:keyword` come out of
      # `SyntaxHighlighter.tokenize_code`.
      #
      # **The last three were listed before anything the spellchecker
      # sees could emit them**, on the stated grounds that "a view which
      # starts calling it" must not silently start spellchecking source
      # code. Ticket #157 is that view: `BodyTokens.for_lines` now runs
      # `tokenize_code` inside a fence, so a fenced line arrives here as
      # `:code` runs interleaved with those three instead of one
      # whole-line `:code`. Every column of a non-empty fenced line is
      # still covered by a skipped kind, so the words checked are
      # exactly the words that were checked before — the foresight paid
      # off, and it is recorded here so the next person does not read
      # the list as dead weight.
      #
      # `:step` is a recipe fence's own words. A recipe note is not checked
      # either (`App#draw_body_pane`).
      #
      # `:heading` and `:emphasis` are deliberately **absent**: they are
      # prose with markers around it, and `## Teh heading` has to be
      # checkable. The markers take care of themselves — `#` and `*` are
      # not letters, so word-splitting drops them without anyone
      # special-casing them.
      SKIPPED_KINDS = {:code, :link, :comment, :string, :keyword, :step}

      # The prose words of one line, given that line's tokens.
      #
      # Tokens are optional because a "plain" or "richtext" note has
      # none: with an empty list every column is prose, which is the
      # right answer for a body with no markdown in it.
      def self.words(line : String, tokens : Array(Token) = [] of Token) : Array(Word)
        chars = line.chars
        return [] of Word if chars.empty?

        skipped = skipped_columns(chars.size, tokens)
        result = [] of Word

        # Whitespace-delimited chunks first, words second. The two-stage
        # split is what lets a chunk be rejected *whole*: `https://x.com`
        # splits into the perfectly-spelled words `https`, `x` and `com`
        # if you go straight to letters, and flags none of them while
        # meaning nothing. Deciding "this chunk is not prose" has to
        # happen while the punctuation that says so is still attached.
        i = 0
        while i < chars.size
          if chars[i].whitespace?
            i += 1
            next
          end
          start = i
          while i < chars.size && !chars[i].whitespace?
            i += 1
          end
          chunk = chars[start...i]
          next if (start...i).any? { |col| skipped[col] }
          next unless prose_chunk?(chunk)
          chunk_words(chunk, start, result)
        end

        result
      end

      # Every word of `line` that `checker` does not recognise.
      def self.misspelled(line : String, tokens : Array(Token), checker : Checker) : Array(Word)
        words(line, tokens).reject { |w| checker.ok?(w.text) }
      end

      # Plan 1509: each line's misspellings from the last pass, keyed by the
      # line's text and its tokens, so a keystroke re-checks the one line it
      # changed. hunspell on every word of the note was 21% of a typing
      # frame on a 594-line note. A line's answer depends on nothing else
      # but the checker, and a checker whose dictionary changed has a new
      # `generation`, which empties this. Holds only the last pass's lines.
      class LineCache
        NONE = [] of Token

        @entries = {} of {String, Array(Token)} => Array(Word)
        # The checker itself, held, not its object_id: an id can be reused
        # once the old checker is collected, and a held one cannot be.
        @checker : Checker? = nil
        @generation = -1
        getter hits = 0
        getter misses = 0

        # `misspelled` for every line, line i with `tokens[i]` (or none).
        # `generation` is the checker's dictionary generation: anything that
        # changes what `ok?` answers must change it, or be a new checker.
        def lines(lines : Array(String), tokens : Array(Array(Token))?,
                  checker : Checker, generation : Int32) : Array(Array(Word))
          unless checker.same?(@checker) && generation == @generation
            @entries.clear
            @checker = checker
            @generation = generation
          end
          @hits = 0
          @misses = 0
          kept = {} of {String, Array(Token)} => Array(Word)
          result = lines.map_with_index do |line, i|
            line_tokens = tokens ? tokens[i] : NONE
            key = {line, line_tokens}
            words = @entries[key]?
            if words
              @hits += 1
            else
              @misses += 1
              words = Spell.misspelled(line, line_tokens, checker)
            end
            kept[key] = words
          end
          @entries = kept
          result
        end
      end

      # A column-indexed "is this inside a non-prose token" lookup.
      #
      # An array rather than a scan per chunk: a line's tokens are few,
      # but this runs over every line of a buffer and the caller
      # (`BodyMemo`, per #114) is memoising it precisely because the
      # naive version showed up in a frame budget.
      private def self.skipped_columns(size : Int32, tokens : Array(Token)) : Array(Bool)
        skipped = Array(Bool).new(size, false)
        tokens.each do |t|
          next unless SKIPPED_KINDS.includes?(t.kind)
          lo = Math.max(t.start_col, 0)
          hi = Math.min(t.end_col, size)
          (lo...hi).each { |c| skipped[c] = true }
        end
        skipped
      end

      # Is this whitespace-delimited chunk prose at all?
      #
      # Every rejection here is a class of false squiggle, which is the
      # failure mode that makes people switch spellcheck off:
      #
      #   - a digit anywhere      `v1.3.0`, `sha256`, `2026-08-19`
      #   - `_`                   `body_tokens`, `CURRENT_VERSION`
      #   - `/` or `\`            a path, and `https://...`
      #   - `@`                   an address, and a todo.txt `@context`
      #   - `+`                   a todo.txt `+project` tag
      #   - `~`                   `~ninjapanzer`, a home path
      #
      # `and/or` is collateral damage from the `/` rule and is accepted:
      # under-checking is a missing squiggle, over-checking is a wrong
      # one, and only one of those gets reported as a bug.
      private def self.prose_chunk?(chunk : Array(Char)) : Bool
        chunk.none? do |c|
          c.number? || c == '_' || c == '/' || c == '\\' ||
            c == '@' || c == '+' || c == '~'
        end
      end

      # Split one prose chunk into words, appending to `into`.
      #
      # A word is a run of letters, with an apostrophe kept only when a
      # letter follows it — so `don't` and `burl's` stay whole (hunspell
      # gets both right, which is the entire argument for using it) while
      # a quoted `'word'` and a plural possessive `dogs'` shed theirs.
      #
      # A hyphen is a separator, not a word character: `well-known` is
      # checked as `well` and `known`. That is what every editor
      # spellchecker does, and the alternative is asking the dictionary
      # about compounds it does not carry.
      private def self.chunk_words(chunk : Array(Char), offset : Int32, into : Array(Word)) : Nil
        start : Int32? = nil
        i = 0
        while i <= chunk.size
          c = i < chunk.size ? chunk[i] : nil
          in_word =
            if c.nil?
              false
            elsif c.letter?
              true
            elsif (c == '\'' || c == '’') && start
              (i + 1 < chunk.size) && chunk[i + 1].letter?
            else
              false
            end

          if in_word
            start ||= i
          elsif s = start
            emit_word(chunk[s...i], offset + s, into)
            start = nil
          end
          i += 1
        end
      end

      # One candidate word, filtered.
      #
      #   - **Shorter than two letters.** `a` and `I` are words; a lone
      #     letter that is not is almost always a list marker or an
      #     algebra variable.
      #   - **All capitals.** `ADR`, `SQL`, `MCP`, `TODO` — an acronym is
      #     not in any dictionary and is not a typo.
      #   - **A capital after the first letter.** `SQLite`, `BodyMemo`,
      #     `PostgreSQL` — camel case is an identifier, and this is a
      #     notebook people keep code in.
      #
      # The last two under-check on purpose: a genuine typo inside a
      # camel-case identifier goes unflagged, and that is the trade the
      # comment on `prose_chunk?` makes for the same reason.
      private def self.emit_word(letters : Array(Char), start_col : Int32, into : Array(Word)) : Nil
        return if letters.size < 2
        alpha = letters.select(&.letter?)
        return if alpha.size < 2
        return if alpha.all?(&.uppercase?)
        return if alpha.skip(1).any?(&.uppercase?)
        into << Word.new(start_col, start_col + letters.size, letters.join)
      end

      # A live hunspell dictionary.
      #
      # Owns a `Hunhandle*`, and **no hunspell memory outlives a call** —
      # `#suggest` copies the C strings into Crystal ones and frees the
      # list before it returns, under an `ensure`. That rule is
      # `markdown.cr`'s, arrived at there the hard way (ticket #37), and
      # it is cheaper to keep than to rediscover.
      class Checker
        # `nil` rather than an exception when the dictionary is not
        # there. A `crystal build` outside nix bakes in no path at all,
        # and a `.aff`/`.dic` pair can be missing from any install that
        # was assembled by hand — neither is a reason for a notebook to
        # refuse to start. The caller draws no squiggles and says
        # nothing, which is what burl did before this existed.
        def self.open(base : String? = Spell.default_path) : Checker?
          return nil unless base
          aff = "#{base}.aff"
          dic = "#{base}.dic"
          return nil unless File.exists?(aff) && File.exists?(dic)
          handle = LibHunspell.create(aff, dic)
          return nil if handle.null?
          new(handle)
        end

        # Bumped by `#learn`, and read by whoever memoises an answer this
        # checker gave. A learned word changes what *every* previous
        # answer would be, and there is no event for that -- so the
        # counter is the key a cache can hold, rather than every caller
        # remembering to invalidate. See `App`'s `@misspellings_memo`.
        getter generation : Int32 = 0

        private def initialize(@handle : LibHunspell::Handle)
          @closed = false
        end

        def ok?(word : String) : Bool
          return true if @closed
          LibHunspell.spell(@handle, word) != 0
        end

        # Suggestions, best first, capped — hunspell will happily return
        # a dozen, and a menu is not a dictionary.
        def suggest(word : String, limit : Int32 = 8) : Array(String)
          return [] of String if @closed
          list = Pointer(LibC::Char*).null
          count = LibHunspell.suggest(@handle, pointerof(list), word)
          begin
            Array(String).new(Math.min(count, limit)) do |i|
              String.new(list[i])
            end
          ensure
            LibHunspell.free_list(@handle, pointerof(list), count)
          end
        end

        # Teach this handle a word. Persisting it is `Burl::Dictionary`'s
        # (#116); this is the half that makes hunspell stop flagging it,
        # and it is called both by "Add to dictionary" and by
        # `#learn_all` when a database is opened.
        #
        # **The word and its lowercasing, and nothing else derived from
        # it.** The case half is #116's decision, and it is measured
        # rather than reasoned: hunspell applies its own capitalisation
        # rule *upward* only. With `zzzqqq` learned, `zzzqqq`, `Zzzqqq`
        # and `ZZZQQQ` all pass; with `Zzzqqq` learned, `zzzqqq` is still
        # a misspelling. So a proper noun added at the start of a
        # sentence would go on squiggling in the middle of one, and the
        # person would add it a second time -- which is the report that
        # tells you the first add was not enough. Adding the lowercasing
        # beside it costs one C call and answers both directions.
        #
        # It is safe *here* in a way it would not be as a general rule,
        # and the reason is upstream: `Spell.emit_word` never offers an
        # all-capitals word (`SQL` is an acronym, not a typo) nor one
        # with a capital after the first letter (`BodyMemo` is an
        # identifier). Every word that can reach this method is
        # therefore "lowercase, possibly with an initial capital", and
        # lowercasing one loses nothing anybody meant.
        #
        # Both are added with `MODEL_WORD`'s affix flags, so `zzzqqq`
        # learned also passes `zzzqqqs` and `zzzqqq's` (#251). Nothing
        # about the endings is stored: the `dictionary` table keeps the
        # word alone, and every open replays it through here, so a word
        # learned before the endings existed gets them at the next open.
        #
        # `Hunspell_add_with_affix` adds **nothing** when the model word
        # is not in the dictionary, and returns 1 (measured with a model
        # absent from en_US, 2026-10-30). A `BURL_UI_DICT_PATH` pointing
        # at another language would otherwise lose every learned word,
        # so a non-zero answer falls back to a plain add.
        def learn(word : String) : Nil
          return if @closed
          add_like_model(word)
          lower = word.downcase
          add_like_model(lower) unless lower == word
          @generation += 1
        end

        private def add_like_model(word : String) : Nil
          return if LibHunspell.add_with_affix(@handle, word, MODEL_WORD) == 0
          LibHunspell.add(@handle, word)
        end

        # The whole personal dictionary, at the moment a database is
        # opened -- ADR-0022's "the words fed to `Hunspell_add` when the
        # checker is created".
        #
        # There is no `#unlearn` beside it, and that is not an oversight
        # about the C API (`Hunspell_remove` exists). It is that a handle
        # is cheap and a *stale* handle is not: these words belong to the
        # file, so opening a different database must leave none of the
        # previous one's words behind, and closing the handle is the only
        # way to be sure of that without trusting a removal loop to be
        # the exact inverse of every add. `App#reset_to!` reopens rather
        # than subtracts, for the reason every other per-database object
        # there is rebuilt rather than cleared.
        def learn_all(words : Enumerable(String)) : Nil
          words.each { |word| learn(word) }
        end

        def close : Nil
          return if @closed
          @closed = true
          LibHunspell.destroy(@handle)
        end

        def finalize
          close
        end
      end
    end
  end
end
