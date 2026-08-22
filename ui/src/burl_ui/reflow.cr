require "burl-backend/burl"

module Burl
  module UI
    # Reflowing markdown **source** (ticket #158): the two inverse
    # transforms burl had no way to perform, over the buffer rather than
    # over what is drawn.
    #
    #   * `.unwrap` joins a paragraph's hard-wrapped lines into one
    #     logical line. Markdown makes this safe for prose: a softbreak
    #     is a space, so `App#append_inline` already renders the joined
    #     and unjoined forms identically.
    #   * `.fill` hard-wraps to N columns, breaking only at whitespace.
    #
    # ## This is not `Settings#wrap_at`, and the distinction is the point
    #
    # `wrap_at` (`"window"`/`"60"`/`"80"`/`"100"` -> `#wrap_columns` ->
    # `App#body_wrap_columns`) is a **view** preference: it decides where
    # the pane soft-wraps what it draws and never touches a character of
    # the buffer. Nothing in this file is reachable from it. Changing the
    # display wrap must never rewrite anybody's text, and the way that
    # stays true is that the fill column is a separate number the user
    # invokes explicitly (`Settings#fill_columns`), not a reading of the
    # view setting.
    #
    # It does not even *default* from `wrap_at`, which the ticket left
    # open. Seeding it would mean choosing "80 columns" in Settings
    # quietly changed what a later Apply writes to disk -- a slower
    # version of the exact failure the rule forbids, and harder to
    # notice because the rewrite arrives on a different day from the
    # click that caused it.
    #
    # ## Raylib-free, and specced rather than photographed
    #
    # The pattern `Burl::Blocks`, `body_selection.cr` and `note_ref.cr`
    # set, for the concrete reason ticket #158 gives: the whole risk here
    # is off-by-one and construct detection, and that belongs in
    # `ui/spec/reflow_spec.cr` rather than in a golden image, which can
    # only ever show one paragraph at one width.
    #
    # ## What must not be reflowed, and how each is kept safe
    #
    # Naive `fmt` over markdown destroys documents. Every entry below is
    # from the ticket's list, and each has a spec.
    #
    #   * **Fenced code** -- opener, body and closer emitted unchanged,
    #     in both directions. Whitespace is content in there.
    #   * **Indented code** (four spaces at the start of a block) --
    #     likewise. Not on the ticket's list but the same failure, and
    #     free to handle once the block scan exists.
    #   * **GFM tables** -- line-per-row, so joining one destroys it. Any
    #     run holding a delimiter row (`|---|:--:|`), or beginning with a
    #     `|`, is emitted verbatim as a whole.
    #   * **Setext headings** -- `===`/`---` under a paragraph is an
    #     *underline*. Joining the line above it makes it the heading of
    #     something else, or silently a thematic break. A run followed by
    #     an underline is emitted verbatim, both halves. (#157 is in
    #     flight on the same ambiguity in the *renderer*; this file takes
    #     no position on it beyond refusing to touch the text.)
    #   * **GFM hard breaks** -- two or more trailing spaces, or an odd
    #     number of trailing backslashes. These *mean* "break here", so
    #     they end a segment: the lines either side are never joined, and
    #     the marker itself is preserved rather than eaten as trailing
    #     whitespace.
    #   * **List items** -- continuation lines join into their item and
    #     two items never merge. A filled item keeps its marker on the
    #     first line and gets a hanging indent of the marker's width on
    #     the rest.
    #   * **Block quotes** -- the `>` prefix is stripped, the inside is
    #     reflowed by the same code, and the *first line's own* prefix is
    #     re-applied to every output line. Its own, so that a quote
    #     written `>text` does not come back as `> text`: rewriting
    #     characters nobody asked to change is the line this whole
    #     feature has to stay on the right side of.
    #   * **Thematic breaks, ATX headings, blank lines** -- block
    #     boundaries, emitted alone and unchanged.
    #
    # ## Never break inside a link
    #
    # `Burl::WikiLinks`' scanner **is per-line** -- its own header says a
    # link never spans a newline, and `.extract` stops at `\n` -- so a
    # fill that put a line break inside `[[Storage engine::<id>]]` would
    # sever the link, and every symptom is silent: the note stops
    # appearing in the target's backlinks, the bound id survives in the
    # text as garbage, and nothing anywhere reports an error. That is
    # checked rather than assumed (`reflow_spec.cr`), and the answer is
    # `.protected_ranges`, which treats a wikilink as one unbreakable
    # unit however many spaces are inside it.
    #
    # Inline code spans and `[text](url)` get the same treatment for the
    # same reason: a break inside either is a construct that stops
    # parsing, quietly.
    #
    # ## What it deliberately does not do
    #
    # Reflow a whole note, or anything automatic on save. Both are the
    # ticket's out-of-scope, and the reason is `ADR-0016` part 3: **a
    # block is a line** (`notes.body == group_concat(blocks.text,
    # char(10))`), and line granularity *is* the merge granularity. A
    # reflow rewrites every block row in a paragraph while changing
    # nothing about what it renders as, so two devices reflowing the same
    # prose at different widths produce a total conflict over identical
    # output. That is survivable for a command somebody invoked and not
    # for one that fires on every save.
    module Reflow
      # --- the two public transforms ------------------------------------

      # Join each reflowable run into one line per segment.
      def self.unwrap(text : String) : String
        transform(text, nil)
      end

      # Hard-wrap each reflowable run to `columns`, breaking only at
      # whitespace and never inside a link or a code span.
      #
      # A word longer than the budget goes on a line of its own and
      # overruns it. That is not a fallback, it is the only correct
      # answer: the alternative is breaking inside a URL.
      def self.fill(text : String, columns : Int32) : String
        transform(text, {columns, 1}.max)
      end

      # The run of lines one invocation with no selection acts on: the
      # paragraph containing `row`.
      #
      # The ticket says "the block the caret is in", and under ADR-0016
      # a block is exactly one line -- which makes it the one scope for
      # which unwrap is guaranteed to do nothing at all. So the caret
      # scope is the paragraph its block belongs to, which is what the
      # gesture means in every editor that has it, and a selection is
      # still how you say "these lines and no others".
      #
      # Stops at blank lines and at fences. Blank lines because they are
      # the block boundary markdown itself uses; fences because a range
      # that *started* inside one would hand `.transform` a first line
      # with no opener above it, and the code inside would be parsed as
      # prose and joined. Everything else -- a heading, a table, a list
      # -- is safe to include, because the transform re-parses the range
      # it is given and emits those verbatim anyway.
      def self.paragraph_range(lines : Array(String), row : Int32) : Range(Int32, Int32)
        return (0..0) if lines.empty?
        row = row.clamp(0, lines.size - 1)
        fenced = fence_map(lines)
        return (row..row) if fenced[row]
        # A caret on a blank line is between paragraphs, not in one.
        # Returning the row alone makes the invocation a no-op rather
        # than reaching for whichever neighbour happens to be closer.
        return (row..row) if blank?(lines[row])
        from = row
        while from > 0 && flowable?(lines[from - 1], fenced[from - 1])
          from -= 1
        end
        to = row
        while to < lines.size - 1 && flowable?(lines[to + 1], fenced[to + 1])
          to += 1
        end
        (from..to)
      end

      # Widens `from..to` until it holds no *partial* fenced block.
      #
      # `.paragraph_range` above never produces one, but a **selection**
      # can and this is the destructive case: hand `.transform` a range
      # whose first line is inside a fence and it sees code with no
      # opener above it, parses it as prose, and joins it. Whitespace in
      # there is content, so that is not a formatting change, it is data
      # loss -- and it is the one way into this module that the user
      # chooses the boundaries of.
      #
      # Widening rather than refusing, because the user did select those
      # lines and a silent no-op is its own kind of wrong; the widened
      # range simply contains the whole block, which `.transform` then
      # emits verbatim. Over-inclusion is free here for exactly that
      # reason: two fenced blocks with no blank line between them can
      # pull each other in, and the result is still both of them
      # untouched.
      def self.snap_to_fences(lines : Array(String), from : Int32, to : Int32) : Range(Int32, Int32)
        return (0..0) if lines.empty?
        from = from.clamp(0, lines.size - 1)
        to = to.clamp(from, lines.size - 1)
        fenced = fence_map(lines)
        # Back to the opener of whatever block `from` was inside; a line
        # that was never fenced stops immediately.
        while from > 0 && fenced[from] && fenced[from - 1]
          from -= 1
        end
        # Forward to the closer, or to the end for an unclosed fence.
        while to < lines.size - 1 && fenced[to] && fenced[to + 1]
          to += 1
        end
        (from..to)
      end

      private def self.flowable?(line : String, fenced : Bool) : Bool
        !fenced && !blank?(line)
      end

      # Which lines are a fence delimiter or inside a fenced block.
      # Computed over the whole document rather than from the range,
      # because "am I inside a fence" is not a question a slice can
      # answer about itself.
      def self.fence_map(lines : Array(String)) : Array(Bool)
        map = Array(Bool).new(lines.size, false)
        open = nil.as(String?)
        lines.each_with_index do |line, i|
          if fence = open
            map[i] = true
            open = nil if closes_fence?(line, fence)
          elsif fence = fence_at(line)
            map[i] = true
            open = fence
          end
        end
        map
      end

      # --- the block scan -----------------------------------------------

      # `columns` nil means unwrap, an Int32 means fill to it. One scan
      # for both, because the two differ only in what a reflowable run
      # becomes -- and a second scan would be a second chance to
      # disagree about what a table is.
      private def self.transform(text : String, columns : Int32?) : String
        lines = text.split('\n')
        sink = [] of String
        i = 0
        while i < lines.size
          i = emit_block(lines, i, columns, sink)
        end
        sink.join('\n')
      end

      # Emits one block starting at `i` and returns the index after it.
      # Always advances, so no input can loop this.
      private def self.emit_block(lines : Array(String), i : Int32,
                                  columns : Int32?, sink : Array(String)) : Int32
        line = lines[i]

        # Fenced code. The closer is emitted too, and an unclosed fence
        # runs to the end of the range -- which is the safe reading: an
        # opener with no closer means everything below it is content.
        if fence = fence_at(line)
          sink << line
          j = i + 1
          while j < lines.size
            sink << lines[j]
            break if closes_fence?(lines[j], fence)
            j += 1
          end
          return j + 1
        end

        # The one-line blocks: boundaries and headings, verbatim.
        if blank?(line) || thematic_break?(line) || atx_heading?(line) || indented_code?(line)
          sink << line
          return i + 1
        end

        if prefix = block_quote_prefix(line)
          j = i
          inner = [] of String
          while j < lines.size && (own = block_quote_prefix(lines[j]))
            inner << lines[j][own.size..]
            j += 1
          end
          # Recursion, so a quoted list or a quoted fence is handled by
          # the code that already knows how, rather than by a second
          # half-parser that only understands quoted prose.
          transform(inner.join('\n'), columns).split('\n').each do |inner_line|
            sink << (inner_line.empty? ? prefix.rstrip : prefix + inner_line)
          end
          return j
        end

        # A table is judged over its whole run, because its delimiter row
        # is on the *second* line: the first line of a table looks
        # exactly like a paragraph.
        run_end = i
        while run_end < lines.size && !blank?(lines[run_end]) && !fence_at(lines[run_end])
          run_end += 1
        end
        if table_run?(lines, i, run_end)
          (i...run_end).each { |k| sink << lines[k] }
          return run_end
        end

        if marker = list_marker(line)
          content = [line[marker.size..]]
          j = i + 1
          # An item's continuation stops short of a four-space indent
          # *relative to its own content column*, which is where a code
          # block starts inside a list item. Without that, an item with
          # an indented code sample under it would have the sample joined
          # into the item's prose.
          while j < lines.size && continuation?(lines[j]) &&
                indent_of(lines[j]) < marker.size + 4
            content << lines[j].lstrip
            j += 1
          end
          emit_flow(content, marker, " " * marker.size, columns, sink)
          return j
        end

        # Ordinary paragraph, and the setext check that has to happen
        # after it is gathered rather than before.
        content = [line]
        j = i + 1
        while j < lines.size && continuation?(lines[j])
          content << lines[j]
          j += 1
        end
        if j < lines.size && setext_underline?(lines[j])
          (i..j).each { |k| sink << lines[k] }
          return j + 1
        end
        indent = line[0, indent_of(line)]
        emit_flow(content.map(&.lstrip), indent, indent, columns, sink)
        j
      end

      # --- one reflowable run --------------------------------------------

      # `content` is prefix-free: the caller has already taken the list
      # marker or the paragraph's indent off, and hands back what to put
      # in front of the first output line and what to put in front of the
      # rest. For a paragraph those are the same string; for a list item
      # they are the marker and its hanging indent.
      private def self.emit_flow(content : Array(String),
                                 prefix_first : String, prefix_rest : String,
                                 columns : Int32?, sink : Array(String)) : Nil
        first = true
        split_hard_breaks(content).each do |(segment, marker)|
          joined = segment.map(&.strip).reject(&.empty?).join(' ')
          prefix = first ? prefix_first : prefix_rest
          if joined.empty?
            # An empty list item (`- ` with nothing after it). Emitted as
            # it arrived rather than tidied, because trimming the marker's
            # own trailing space would be this feature rewriting a
            # character nobody asked it to touch.
            sink << prefix + marker
          elsif columns.nil?
            sink << prefix + joined + marker
          else
            wrapped = wrap(joined, columns, prefix, prefix_rest)
            wrapped[-1] = wrapped[-1] + marker
            wrapped.each { |l| sink << l }
          end
          first = false
        end
      end

      # A GFM hard break ends a segment: the lines either side of it are
      # never joined, in either direction, and the marker survives.
      # Everything else in the run is one segment.
      private def self.split_hard_breaks(content : Array(String)) : Array({Array(String), String})
        segments = [] of {Array(String), String}
        current = [] of String
        content.each do |line|
          if marker = hard_break_marker(line)
            current << line[0, line.size - marker.size]
            segments << {current, marker}
            current = [] of String
          else
            current << line
          end
        end
        segments << {current, ""} unless current.empty?
        segments
      end

      # The trailing text that means "break here", or nil.
      #
      # Two or more spaces, or an *odd* number of trailing backslashes --
      # odd because `foo\\` is an escaped backslash that renders as
      # `foo\` and means nothing about line breaks, and eating it would
      # change what the paragraph says.
      private def self.hard_break_marker(line : String) : String?
        stripped = line.rstrip
        return nil if stripped.empty?
        trailing = line[stripped.size..]
        return trailing if trailing.size >= 2 && trailing.each_char.all? { |c| c == ' ' }
        backslashes = 0
        idx = stripped.size - 1
        while idx >= 0 && stripped[idx] == '\\'
          backslashes += 1
          idx -= 1
        end
        return line[(stripped.size - 1)..] if backslashes.odd?
        nil
      end

      # --- wrapping ------------------------------------------------------

      # Greedy, breaking only at whitespace that is not inside a
      # protected unit. `columns` counts characters including the prefix,
      # which is what makes "80 columns" mean what a person looking at
      # the file means by it.
      private def self.wrap(text : String, columns : Int32,
                            first_prefix : String, rest_prefix : String) : Array(String)
        units = units_of(text)
        return [first_prefix + text] if units.empty?
        sink = [] of String
        current = first_prefix + units[0][0]
        gap = units[0][1]
        (1...units.size).each do |k|
          word, next_gap = units[k]
          if current.size + gap.size + word.size <= columns
            current += gap + word
          else
            sink << current
            current = rest_prefix + word
          end
          gap = next_gap
        end
        sink << current
        sink
      end

      # The run's words, each with the whitespace that followed it.
      #
      # The gap is carried rather than normalised to one space because
      # collapsing `sentence.  Next` to a single space is a rewrite of
      # characters nobody asked to change -- the same rule the block
      # quote prefix follows. A gap only disappears where the line
      # actually breaks, which is what a line break is.
      private def self.units_of(text : String) : Array({String, String})
        ranges = protected_ranges(text)
        units = [] of {String, String}
        i = 0
        n = text.size
        while i < n
          start = i
          while i < n && !breakable?(text, i, ranges)
            i += 1
          end
          word = text[start...i]
          gap_start = i
          while i < n && breakable?(text, i, ranges)
            i += 1
          end
          units << {word, text[gap_start...i]} unless word.empty?
        end
        units
      end

      private def self.breakable?(text : String, index : Int32,
                                  ranges : Array({Int32, Int32})) : Bool
        return false unless text[index].whitespace?
        ranges.none? { |(from, to)| index >= from && index < to }
      end

      # Character ranges a line break may never land inside: wikilinks,
      # inline code spans, and inline `[text](url)` links.
      #
      # Wikilinks come from `Burl::WikiLinks.extract` rather than from a
      # second bracket scanner here, which is the same "one scanner,
      # several consumers" rule that module's own header states: a
      # reflow that disagreed with the extractor about where a link ends
      # would protect the wrong characters and sever the link anyway.
      def self.protected_ranges(text : String) : Array({Int32, Int32})
        ranges = [] of {Int32, Int32}
        wiki = {} of Int32 => Int32
        WikiLinks.extract(text).each { |ref| wiki[ref.start] = ref.start + ref.size }
        i = 0
        n = text.size
        while i < n
          if stop = wiki[i]?
            ranges << {i, stop}
            i = stop
            next
          end
          case text[i]
          when '`'
            if stop = code_span_end(text, i)
              ranges << {i, stop}
              i = stop
              next
            end
          when '['
            if stop = inline_link_end(text, i)
              ranges << {i, stop}
              i = stop
              next
            end
          end
          i += 1
        end
        ranges
      end

      # A backtick run closes on a run of exactly the same length, which
      # is CommonMark's rule and the reason `` ` `` can appear inside a
      # `` `` code span `` ``.
      private def self.code_span_end(text : String, start : Int32) : Int32?
        n = text.size
        open = 1
        while start + open < n && text[start + open] == '`'
          open += 1
        end
        i = start + open
        while i < n
          if text[i] == '`'
            run = 1
            while i + run < n && text[i + run] == '`'
              run += 1
            end
            return i + run if run == open
            i += run
          else
            i += 1
          end
        end
        nil
      end

      # `[label](target)`, brackets and parentheses counted so that a
      # nested `[ ]` in the label or a `( )` in the target does not end
      # it early. Anything that does not close is not a link and is not
      # protected.
      private def self.inline_link_end(text : String, start : Int32) : Int32?
        n = text.size
        depth = 0
        i = start
        while i < n
          case text[i]
          when '[' then depth += 1
          when ']'
            depth -= 1
            break if depth.zero?
          end
          i += 1
        end
        return nil unless i < n && depth.zero?
        i += 1
        return nil unless i < n && text[i] == '('
        depth = 0
        while i < n
          case text[i]
          when '(' then depth += 1
          when ')'
            depth -= 1
            return i + 1 if depth.zero?
          end
          i += 1
        end
        nil
      end

      # --- line classification -------------------------------------------

      private def self.blank?(line : String) : Bool
        line.blank?
      end

      private def self.indent_of(line : String) : Int32
        line.size - line.lstrip.size
      end

      # An indented code block: four spaces (or a tab) at the *start of a
      # block*. Only asked at that position -- inside a paragraph or a
      # list item an indented line is a continuation, which is why this
      # is not part of `#continuation?`.
      private def self.indented_code?(line : String) : Bool
        line.starts_with?("    ") || line.starts_with?('\t')
      end

      # The opening (or closing) delimiter of a fenced block: three or
      # more backticks or tildes, indented at most three spaces.
      private def self.fence_at(line : String) : String?
        indent = indent_of(line)
        return nil if indent > 3
        rest = line.lstrip
        char = rest[0]?
        return nil unless char == '`' || char == '~'
        run = 0
        while run < rest.size && rest[run] == char
          run += 1
        end
        return nil if run < 3
        # An info string may not contain a backtick, which is what keeps
        # `` `a` `` in a paragraph from reading as a fence.
        return nil if char == '`' && rest[run..].includes?('`')
        rest[0, run]
      end

      private def self.closes_fence?(line : String, fence : String) : Bool
        closer = fence_at(line)
        return false unless closer
        closer[0] == fence[0] && closer.size >= fence.size && line.lstrip[closer.size..].blank?
      end

      private def self.atx_heading?(line : String) : Bool
        return false if indent_of(line) > 3
        rest = line.lstrip
        hashes = 0
        while hashes < rest.size && rest[hashes] == '#'
          hashes += 1
        end
        return false if hashes < 1 || hashes > 6
        rest.size == hashes || rest[hashes].whitespace?
      end

      # `---`, `***`, `___`: three or more of one character, spaces
      # allowed between them and nothing else on the line.
      private def self.thematic_break?(line : String) : Bool
        return false if indent_of(line) > 3
        rest = line.strip
        char = rest[0]?
        return false unless char == '-' || char == '*' || char == '_'
        count = 0
        rest.each_char do |c|
          next if c == ' ' || c == '\t'
          return false unless c == char
          count += 1
        end
        count >= 3
      end

      # `===` or `---` alone on a line. Only ever consulted immediately
      # under a gathered run, where CommonMark makes setext win over the
      # thematic break the second form would otherwise be.
      private def self.setext_underline?(line : String) : Bool
        return false if indent_of(line) > 3
        rest = line.strip
        return false if rest.empty?
        char = rest[0]
        return false unless char == '=' || char == '-'
        rest.each_char.all? { |c| c == char }
      end

      # `> `, with the one following space taken when there is one. The
      # literal prefix, not a normalised one -- see the file header.
      private def self.block_quote_prefix(line : String) : String?
        indent = indent_of(line)
        return nil if indent > 3
        return nil unless line[indent]? == '>'
        stop = indent + 1
        stop += 1 if line[stop]? == ' '
        line[0, stop]
      end

      # `- `, `* `, `+ `, `1. `, `1) ` -- the whole prefix including its
      # indent and the whitespace after the marker, which is what a
      # hanging indent has to match.
      private def self.list_marker(line : String) : String?
        indent = indent_of(line)
        return nil if indent > 3
        i = indent
        char = line[i]?
        if char == '-' || char == '*' || char == '+'
          i += 1
        else
          digits = 0
          while line[i + digits]?.try(&.number?)
            digits += 1
          end
          return nil if digits.zero? || digits > 9
          i += digits
          delim = line[i]?
          return nil unless delim == '.' || delim == ')'
          i += 1
        end
        # A marker with nothing after it is a marker; a marker with a
        # non-space after it (`-x`) is not one at all.
        spaces = 0
        while line[i + spaces]? == ' '
          spaces += 1
        end
        return nil if spaces.zero? && i < line.size
        line[0, i + spaces]
      end

      # Whether `line` continues the run above it rather than starting
      # something of its own. Every block opener says no, and so does a
      # setext underline -- which is caught by the caller, not joined.
      private def self.continuation?(line : String) : Bool
        return false if blank?(line)
        return false if fence_at(line)
        return false if atx_heading?(line)
        return false if thematic_break?(line)
        return false if setext_underline?(line)
        return false if block_quote_prefix(line)
        return false if list_marker(line)
        return false if table_delimiter_row?(line)
        return false if line.lstrip.starts_with?('|')
        true
      end

      # A GFM delimiter row: cells of `-`, optionally anchored with `:`,
      # separated by pipes. At least one pipe, because `---` on its own
      # is a thematic break or a setext underline and both of those are
      # already somebody else's business.
      private def self.table_delimiter_row?(line : String) : Bool
        stripped = line.strip
        return false unless stripped.includes?('|')
        body = stripped
        body = body[1..] if body.starts_with?('|')
        body = body[0, body.size - 1] if body.ends_with?('|')
        cells = body.split('|')
        return false if cells.empty?
        cells.all? do |cell|
          c = cell.strip
          next false if c.empty?
          c = c[1..] if c.starts_with?(':')
          c = c[0, c.size - 1] if c.ends_with?(':')
          !c.empty? && c.each_char.all? { |ch| ch == '-' }
        end
      end

      # Is the run `from...to` a table? Either it declares itself with a
      # delimiter row, or it is drawn with leading pipes. Judged over the
      # whole run and emitted whole, because half a table is not
      # something worth being clever about.
      private def self.table_run?(lines : Array(String), from : Int32, to : Int32) : Bool
        (from...to).each do |k|
          return true if table_delimiter_row?(lines[k])
        end
        lines[from].lstrip.starts_with?('|')
      end
    end
  end
end
