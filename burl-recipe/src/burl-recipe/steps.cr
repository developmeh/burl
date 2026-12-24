module BurlRecipe
  # Reads one line of a block: a meta line, or a step and what it binds
  # (ADR-0064, sections 2, 3 and 8).
  module Steps
    # Optional words that carry no meaning (ADR-0064, section 3).
    KEYWORDS = %w[Given When Then And]

    # The length of `text`'s leading keyword and the space after it, when
    # a step follows; nil otherwise. The completer offers the step after it
    # (Paul, 2026-11-28).
    def self.keyword_prefix(text : String) : Int32?
      m = text.match(/\A(?:#{KEYWORDS.join('|')})\s+(?=\S)/) || return nil
      m[0].size
    end

    # The meta lines a `Recipe:` takes. A verb's are `Doc:` and its slots.
    RECIPE_META = %w[Doc Schedule Trigger Wait Limit]
    CONDITIONS  = ["Skip if", "Only if"]

    # The line at `i`, and whether it ends in `:` and so takes the table
    # or text block under it.
    def self.read(reader : Parser::Reader, i : Int32, stripped : String, in_meta : Bool) : {Line, Bool}
      raw = reader.text(i)
      n = reader.number(i)
      kind = reader.kind
      if meta = meta(kind, raw, n, in_meta)
        misplaced(reader, meta, kind) unless in_meta
        return {meta, false}
      end
      first = stripped.split(limit: 2).first
      if kind.try { |k| k.example? || k.background? }
        case first
        when "Sample" then return sample(reader, raw, n)
        when "Run"    then return run(reader, raw, n)
        when "Expect" then return {Expect.new(n, Lexer.tokens(raw)[1..]), false}
        end
      end
      step(reader, raw, n)
    end

    # A step whose line ended in `:` gets what was under it; a `Sample`
    # gets its text block. Anything else is returned as it was.
    def self.attach(line : Line, attached : Attached?) : Line
      return line unless attached
      case line
      in Step   then line.copy_with(attached: attached)
      in Sample then attached.is_a?(DocString) ? line.copy_with(text: attached) : line
      in Meta, RunLine, Expect
        line
      end
    end

    def self.step(reader : Parser::Reader, raw : String, n : Int32) : {Step, Bool}
      indent = raw.size - raw.lstrip.size
      tokens = Lexer.tokens(raw)
      keyword = nil
      if tokens.size >= 2 && tokens[0].kind.word? && KEYWORDS.includes?(tokens[0].text)
        keyword = tokens.shift
      end
      tokens, takes = colon(tokens)
      tokens, skip = or_skip(tokens)
      names = names(tokens)
      tokens = tokens[0, tokens.size - (2 * names.size)] unless names.empty?
      json_problems(reader, n, tokens)
      {Step.new(n, indent, keyword, tokens, names, nil, skip), takes}
    end

    # `or skip` at the end of a step (note 2943), taken off its words, as
    # one token over the two. The step keeps at least one word before it.
    private def self.or_skip(tokens : Array(Token)) : {Array(Token), Token?}
      return {tokens, nil} if tokens.size < 3
      joint, word = tokens[-2], tokens[-1]
      return {tokens, nil} unless joint.kind.word? && word.kind.word? && joint.text == "or" && word.text == "skip"
      {tokens[0...-2], joint.copy_with(text: "or skip", stop: word.stop)}
    end

    # The names a step's line ends with: `as a`, or `as a and b and rest`
    # (RL8, REVIEW 2468 item 1). Read from the end, so a verb whose own
    # words hold `and` (`Archive both {a: note} and {b: note}`) keeps them:
    # the names start at the last `as` that only names and `and`s follow,
    # and the step keeps at least one word before it.
    private def self.names(tokens : Array(Token)) : Array(Token)
      names = [] of Token
      k = tokens.size - 1
      while k >= 2 && tokens[k].kind.word? && tokens[k - 1].kind.word?
        names.unshift(tokens[k])
        joint = tokens[k - 1].text.downcase
        return names if joint == "as"
        break unless joint == "and"
        k -= 2
      end
      [] of Token
    end

    # A trailing `:` on the last word marks a step that takes the table or
    # text under it. The colon is not part of the word.
    private def self.colon(tokens : Array(Token)) : {Array(Token), Bool}
      last = tokens.last? || return {tokens, false}
      return {tokens, false} unless last.kind.word? && last.text.ends_with?(':')
      if last.text == ":"
        tokens.pop
      else
        tokens[-1] = last.copy_with(text: last.text[0...-1], stop: last.stop - 1)
      end
      {tokens, true}
    end

    private def self.json_problems(reader : Parser::Reader, n : Int32, tokens : Array(Token)) : Nil
      tokens.each do |t|
        next if !t.kind.json? || t.closed
        reader.problem(n, t.start, t.stop, "Fix this JSON value: check its brackets, quotes and commas")
      end
    end

    private def self.meta(kind : BlockKind?, raw : String, n : Int32, in_meta : Bool) : Meta?
      stripped = raw.lstrip
      at = raw.size - stripped.size
      case kind
      when BlockKind::Recipe
        recipe_meta(stripped, at, n)
      when BlockKind::Verb
        verb_meta(stripped, at, n, in_meta)
      end
    end

    private def self.recipe_meta(stripped : String, at : Int32, n : Int32) : Meta?
      RECIPE_META.each do |key|
        next unless stripped.starts_with?("#{key}:")
        return keyed(key, stripped, at, n, key.size + 1)
      end
      CONDITIONS.each do |key|
        next unless stripped.starts_with?("#{key} ")
        return keyed(key, stripped, at, n, key.size)
      end
      nil
    end

    # Under a verb, `Doc:` and one `<slot>: <meaning>` line per slot. A
    # `Schedule:`, `Trigger:`, `Wait:` or `Limit:` there is not a slot.
    private def self.verb_meta(stripped : String, at : Int32, n : Int32, in_meta : Bool) : Meta?
      return keyed("Doc", stripped, at, n, 4) if stripped.starts_with?("Doc:")
      return nil unless in_meta
      m = stripped.match(/\A([A-Za-z_][A-Za-z0-9_]*):\s/) || return nil
      return nil if %w[Schedule Trigger Wait Limit].includes?(m[1])
      keyed(m[1], stripped, at, n, m[1].size + 1)
    end

    private def self.keyed(key : String, stripped : String, at : Int32, n : Int32, skip : Int32) : Meta
      rest = stripped[skip..]
      Meta.new(n, key, at, rest.strip, at + skip + (rest.size - rest.lstrip.size))
    end

    # A `Doc:`, `Schedule:`, `Trigger:` or condition line after a step. A verb's slot
    # lines are not checked here: after a step, `items: ...` is read as a
    # step, and its own mark says no verb reads it.
    #
    # Its fix moves it up under the block's last meta line, or its header,
    # and the lines it passes move down one, in their order.
    private def self.misplaced(reader : Parser::Reader, meta : Meta, kind : BlockKind?) : Nil
      header = kind.try(&.verb?) ? "Verb:" : "Recipe:"
      to = reader.meta_end + 1
      passed = (to...meta.line).map { |n| reader.line_text(n) }
      fix = Edit.new(to, [reader.line_text(meta.line)] + passed)
      reader.problem(meta.line, meta.at, meta.value_at,
        "Move this #{meta.key} line up, under #{header} and above the first step", fix)
    end

    private def self.sample(reader : Parser::Reader, raw : String, n : Int32) : {Sample, Bool}
      tokens, takes = colon(Lexer.tokens(raw)[1..])
      target = tokens.first?.try { |t| t.kind.link? ? t : nil }
      reader.problem(n, 0, raw.size, "Write the sample's note as a link: Sample [[Title]]:") unless target
      {Sample.new(n, target, nil), takes}
    end

    private def self.run(reader : Parser::Reader, raw : String, n : Int32) : {RunLine, Bool}
      rest = raw.lstrip[3..]
      return {RunLine.new(n, nil), false} if rest.strip.empty?
      pad = raw.size - rest.size
      call, takes = step(reader, " " * pad + rest, n)
      {RunLine.new(n, call), takes}
    end
  end
end
