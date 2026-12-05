require "./cmark_doc"
require "./wiki_links"

module Burl
  # The placeholders a template's text is filled in with when it is copied
  # (plan 430, slice 1c; Paul, 2026-11-18, S1-3: *"Any note, with
  # placeholders"*): `{today}`, `{yesterday}` and `{title}`. Any other
  # `{word}` is left as written, as the ruled option said, so a brace that
  # is not one of the three is never touched.
  module Placeholders
    NAMES = {"today", "yesterday", "title"}

    PATTERN = /\{(today|yesterday|title)\}/

    # The value of each placeholder, for a copy titled `title` made on
    # `day`. Dates are written as todo.txt writes them, `2026-11-18`.
    def self.values(title : String, day : Time) : Hash(String, String)
      {"today"     => day.to_s("%Y-%m-%d"),
       "yesterday" => day.shift(days: -1).to_s("%Y-%m-%d"),
       "title"     => title}
    end

    # `text` with each `{name}` of `NAMES` replaced by its value.
    #
    # When `markdown` is true, the parser decides what is code (Paul, T-1:
    # *"Copied as written"*), not a scan of fences and backticks
    # (burl-support's T3: an indented block, a fence inside a quote or a
    # list, a closer with an info string, and a span over two lines all
    # fooled the scan). Each occurrence is replaced by a private-use marker
    # the parser treats as text, the marked body is parsed, and an
    # occurrence whose marker is in a code block or code span keeps its
    # placeholder; every other is filled. Raw HTML is not code to the
    # parser, so `<pre>{today}</pre>` is filled. A value filled inside
    # `[[...]]` drops `[`, `]`, `|` and newlines, has every run of colons
    # flattened to one and any colon at its ends dropped, so a title cannot
    # close the link or forge a bound id in it (burl-support's T4, and its
    # `::::` re-read). The markers are two private-use characters the text
    # does not already hold, so a template holding such glyphs is filled
    # around them, never through them (burl-support's M1).
    def self.fill(text : String, values : Hash(String, String), markdown : Bool) : String
      pattern = pattern_for(values)
      return text unless text.matches?(pattern)
      open, close = markers_for(text)
      found = [] of String
      marked = text.gsub(pattern) do |_, m|
        found << m[1]
        "#{open}#{found.size - 1}#{close}"
      end
      seen = Regex.new("#{Regex.escape(open.to_s)}(\\d+)#{Regex.escape(close.to_s)}")
      code = markdown ? in_code(marked, seen) : Set(Int32).new
      linked = in_links(marked, seen)
      found_values = found.map_with_index do |name, k|
        value = code.includes?(k) ? "{#{name}}" : values[name]
        linked.includes?(k) && !code.includes?(k) ? in_link(value) : value
      end
      marked.gsub(seen) { |_, m| found_values[m[1].to_i] }
    end

    # The `{name}`s `values` fills: the three, or with a row's fields beside
    # them when a recipe step is given rows (plan 430, RL4). Any other
    # `{word}` is still left as written.
    private def self.pattern_for(values : Hash(String, String)) : Regex
      return PATTERN if values.size == NAMES.size && NAMES.all? { |name| values.has_key?(name) }
      Regex.new("\\{(#{values.keys.map { |name| Regex.escape(name) }.join('|')})\\}")
    end

    # A value as it may sit inside `[[...]]`: no bracket, bar or newline,
    # no `::` however many colons it held, and no colon at either end.
    private def self.in_link(value : String) : String
      value.gsub(/[\[\]|\n]/, "").gsub(/:+/, ":").strip(':')
    end

    # Two adjacent private-use characters that `text` does not hold, to
    # mark occurrences with: no markdown construct reads them as syntax.
    private def self.markers_for(text : String) : {Char, Char}
      (0xE000..0xF8FE).step(2).each do |cp|
        open, close = cp.chr, (cp + 1).chr
        return {open, close} unless text.includes?(open) || text.includes?(close)
      end
      raise ArgumentError.new("no private-use pair is free in this text")
    end

    # The occurrences whose markers the parser puts in code.
    private def self.in_code(marked : String, seen : Regex) : Set(Int32)
      code = Set(Int32).new
      root = CmarkDoc.parse(marked)
      begin
        walk(root) do |p|
          type = CmarkDoc.core_type(p)
          next unless type.code? || type.code_block?
          literal = Cmark::LibCmark.cmark_node_get_literal(p)
          next if literal.null?
          String.new(literal).scan(seen) { |m| code << m[1].to_i }
        end
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      code
    end

    # The occurrences that sit inside a `[[...]]` link.
    private def self.in_links(marked : String, seen : Regex) : Set(Int32)
      linked = Set(Int32).new
      WikiLinks.extract(marked).each do |ref|
        marked[ref.start, ref.size].scan(seen) { |m| linked << m[1].to_i }
      end
      linked
    end

    private def self.walk(p : Cmark::LibCmark::CmarkNode*, &block : Cmark::LibCmark::CmarkNode* ->) : Nil
      yield p
      child = Cmark::LibCmark.cmark_node_first_child(p)
      until child.null?
        walk(child, &block)
        child = Cmark::LibCmark.cmark_node_next(child)
      end
    end
  end
end
