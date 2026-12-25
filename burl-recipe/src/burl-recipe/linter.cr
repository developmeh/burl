module BurlRecipe
  # The marks on a recipe note, or on one ```recipe fence, with a reason a
  # person can act on (plan 430, slice 2; ADR-0064, slice RL2). It reads
  # the parser's IR once: the parser's own problems, then each block's
  # header, meta lines and steps, which verb each step calls and with
  # which values, and the names each step binds.
  class Linter
    DATE_WORDS = %w[today yesterday tomorrow]

    # The built-in that cannot be fully undone, and the gray note its step
    # gets (REVIEW 2194, Paul's answer A).
    ARCHIVE      = "note.archive"
    ARCHIVE_NOTE = "Archive cannot be fully undone: its version history is not kept."

    # Each step that read as exactly one verb or clause, after a run: the
    # readings CALLS lists and the verb ink draws, so they are always the
    # linter's own.
    getter reads : Array(StepRead)

    # `slot` is true for a verb's own slot, bound by its pattern rather
    # than by `as` on a step.
    record Binding, kind : Kind, line : Int32, slot : Bool = false

    # The names bound so far in the block the run ended in, each with its
    # kind and line: what the completer offers for a slot.
    getter bindings : Hash(String, Binding)

    @problems = [] of Problem
    @reads = [] of StepRead
    @bindings = {} of String => Binding
    @background = {} of String => Binding
    # The fields of the rows the step being read is given (RL4).
    @fields : Array(String)? = [] of String
    @parsed : NoteModule
    @lines : Array(String)
    @first : Int32
    @locals : Array(Signature)

    # `text` is a recipe note's body, or a fence's lines joined, whose
    # first line is note line `first`; `fence` says which. `example` is the
    # line of one `Example:` block to read as it runs (plan 430, RL7): its
    # steps and the `Background:` block's are read too, the background's
    # names bound for the example. Without it, neither is read: their
    # links name notes the example's samples make, which this notebook
    # need not hold.
    def initialize(text : String, @vocabulary : Vocabulary, @graph : Graph,
                   @note_id : Int64? = nil, @fence = false, @first = 1, title = "",
                   @example : Int32? = nil)
      @lines = text.split('\n')
      @parsed = @fence ? Parser.fence(@lines, @first) : Parser.note(text)
      @locals = @fence ? [] of Signature : Vocabulary.private_clauses(@parsed, title, @note_id)
    end

    def run : Array(Problem)
      @problems.concat(@parsed.problems)
      headless if !@fence && !@parsed.blocks.first?.try { |b| !b.kind.headless? }
      @parsed.blocks.each { |block| block(block) }
      local_cycles
      self_calls
      unused_names
      @problems.sort_by! { |p| {p.line, p.start} }
    end

    # A call to one of this note's private verbs that leads back to the
    # block it is written in, directly or through other private verbs. A
    # verb may not reach itself, here as across notes, and the runner
    # would otherwise plan it forever. A verb's calls to itself, from one of
    # its clauses to another, are `#self_calls`'s to check.
    private def local_cycles : Nil
      calls = @reads.select { |read| read.signature.origin.local? && !same_verb?(read) }
      edges = Hash(Int32, Array(Int32)).new { |h, k| h[k] = [] of Int32 }
      calls.each { |read| edges[read.block] << read.signature.line }
      calls.each do |read|
        next unless reaches?(edges, read.signature.line, read.block)
        add(read.line, read.words.first[0], read.words.last[1],
          "Cycle: this step calls this note's #{read.signature.label} (line #{read.signature.line}), which leads back here. Remove one of the calls in the loop.")
      end
    end

    private def reaches?(edges : Hash(Int32, Array(Int32)), from : Int32, to : Int32) : Bool
      seen = Set(Int32).new
      queue = [from]
      until queue.empty?
        at = queue.shift
        return true if at == to
        next if seen.includes?(at)
        seen << at
        queue.concat(edges[at]? || [] of Int32)
      end
      false
    end

    def add(line : Int32, start : Int32, stop : Int32, message : String) : Nil
      @problems << Problem.new(line, start, stop, message)
    end

    def raw(line : Int32) : String
      @lines[line - @first]? || ""
    end

    # A recipe-format note whose first line is no header.
    private def headless : Nil
      add(@first, 0, raw(@first).size, "A recipe note starts with \"Recipe: <name>\" or \"Verb: <pattern>\".")
    end

    private def block(block : Block) : Nil
      @bindings = {} of String => Binding
      case block.kind
      when .recipe?
        add(block.line, 0, raw(block.line).size, "Name the recipe after \"Recipe:\".") if block.head.empty?
      when .verb?
        verb_head(block)
      when .background?
        lone_background(block)
      end
      return samples(block) unless runs?(block)
      @bindings = @background.dup if block.kind.example?
      lines = block.lines
      lines.each { |line| line(block, line) }
      @bound[block.line] = @bindings
      @background = @bindings.dup if block.kind.background?
    end

    private def line(block : Block, line : Line) : Nil
      case line
      in Meta   then meta(block, line)
      in Step   then step_line(block, line)
      in Sample then sample_format(line)
      in Expect then expect(line)
      in RunLine
        nil # Run is planned by the backend
      end
    end

    # Whether `block`'s steps are read: every block but an example or the
    # background, and those two when this run reads that example.
    private def runs?(block : Block) : Bool
      return true unless block.kind.example? || block.kind.background?
      example = @example || return false
      block.kind.background? || block.line == example
    end

    # A block whose steps are not read still has its samples' formats
    # and its `Expect` lines checked, so a note marks a sample that could
    # never be made and an expectation burl could never check.
    private def samples(block : Block) : Nil
      # A local of its own name: ameba reads `.lines.each` as String#lines.
      written = block.lines
      written.each do |line|
        sample_format(line) if line.is_a?(Sample)
        expect(line) if line.is_a?(Expect)
      end
    end

    private def sample_format(sample : Sample) : Nil
      text = sample.text || return
      return if Examples.format(text)
      open = raw(text.line)
      at = open.size - open.lstrip.size
      add(text.line, at, open.size,
        "\"#{text.format}\" is not a note format. Name one of: #{Examples::FORMATS.keys.join(", ")}.")
    end

    # An `Expect` line that says nothing burl can check (RL7), marked with
    # every form there is.
    private def expect(line : Expect) : Nil
      said = Expectations.parse(line.tokens)
      return unless said.is_a?(String)
      open = raw(line.line)
      span = line.tokens.empty? ? {open.size - open.lstrip.size, open.size} : {line.tokens[0].start, line.tokens[-1].stop}
      add(line.line, span[0], span[1], said)
    end

    # A `Background:` runs before each example, so a note with none has
    # nothing for it to run before.
    private def lone_background(block : Block) : Nil
      return unless Examples.blocks(@parsed).empty?
      add(block.line, 0, raw(block.line).size, "This note has no Example: for this background to run before.")
    end

    # A recipe's `Schedule:` line, and its conditions: a `Skip if` or
    # `Only if` line says a clause from the built-in set (slice RL6), and
    # one that says none is marked with every form there is.
    private def meta(block : Block, meta : Meta) : Nil
      return unless block.kind.recipe?
      tokens = Lexer.tokens(raw(meta.line))
      case meta.key
      when "Schedule"
        @problems.concat(Schedule.check(tokens, meta.line))
      when "Trigger"
        trigger(block, meta, tokens)
      when "Wait", "Limit"
        pace(block, meta, tokens)
      when "Skip if", "Only if"
        condition(block, meta.key, tokens, meta.line)
      end
    end

    # A recipe's `Trigger:` line: one to a recipe, in its one form, naming
    # one note this notebook has.
    private def trigger(block : Block, meta : Meta, tokens : Array(Token)) : Nil
      span = {tokens[0].start, tokens[-1].stop}
      if block.lines.find { |l| l.is_a?(Meta) && l.key == "Trigger" } != meta
        return add(meta.line, span[0], span[1], "A recipe has one Trigger: line.")
      end
      link = Trigger.link(tokens) || return add(meta.line, span[0], span[1], Trigger::FORM)
      if DATE_WORDS.any? { |word| link.ref.try(&.target.includes?("{#{word}}")) }
        return add(meta.line, link.start, link.stop, "A trigger names one note, so its link takes no date word.")
      end
      condition_note(link, meta.line)
    end

    # A `Wait:` or `Limit:` line: in a recipe with a `Trigger:` line, but for
    # a limit of found notes, which any recipe may say; in one of its forms,
    # and one of its kind.
    private def pace(block : Block, meta : Meta, tokens : Array(Token)) : Nil
      span = {tokens[0].start, tokens[-1].stop}
      metas = block.lines.compact_map(&.as?(Meta))
      found = meta.key == "Limit" && Trigger.limit_of(meta.value).is_a?(Trigger::Found)
      unless found || metas.any? { |m| m.key == "Trigger" }
        return add(meta.line, span[0], span[1], "#{meta.key}: is for a recipe with a Trigger: line.")
      end
      earlier = metas.take_while { |m| m.line != meta.line }
      if meta.key == "Wait"
        return add(meta.line, span[0], span[1], Trigger::WAIT_FORM) unless Trigger.wait_of(meta.value)
        add(meta.line, span[0], span[1], Trigger::ONE_WAIT) if earlier.any? { |m| m.key == "Wait" }
      else
        said = Trigger.limit_of(meta.value) || return add(meta.line, span[0], span[1], Trigger::LIMIT_FORM)
        twice = earlier.any? { |m| m.key == "Limit" && Trigger.limit_of(m.value).class == said.class }
        add(meta.line, span[0], span[1], Trigger::ONE_LIMIT) if twice
      end
    end

    private def condition(block : Block, key : String, tokens : Array(Token), line : Int32) : Nil
      clause_tokens = tokens[2..]
      case clause = Clause.parse(clause_tokens)
      when String
        span = clause_tokens.empty? ? tokens : clause_tokens
        add(line, span[0].start, span[-1].stop, clause)
      when Clause::Missed
        skip_missed(block, key, tokens, line)
      when Clause::Count, Clause::Child, Clause::Exists, Clause::Line, Clause::Cell
        condition_note(clause.note, line)
      end
    end

    # The note a condition or a trigger names, checked as a step's link is
    # (REVIEW 2192,
    # Paul, 2026-12-05). One this notebook does not have is a problem, so
    # the recipe does not run: the condition could never be true, and a
    # note in another notebook reads the same, since a link names a note
    # in its own notebook (ADR-0059). An archived one gets a gray note and
    # the recipe runs. A link with a date word in it names a different note
    # each day, tomorrow's included, so it is left to the run.
    private def condition_note(token : Token, line : Int32) : Nil
      ref = token.ref || return
      return if DATE_WORDS.any? { |word| ref.target.includes?("{#{word}}") }
      unless id = @vocabulary.resolve.call(ref)
        return add(line, token.start, token.stop, "No note is titled \"#{ref.target}\".")
      end
      return unless @vocabulary.archived.includes?(id)
      @problems << Problem.new(line, token.start, token.stop, "#{ref.target} is archived.", info: true)
    end

    private def skip_missed(block : Block, key : String, tokens : Array(Token), line : Int32) : Nil
      return if block.lines.any? { |l| l.is_a?(Meta) && l.key == "Schedule" }
      add(line, tokens[0].start, tokens[-1].stop, "#{key} missed needs a Schedule: line: there is no schedule to miss.")
    end

    private def step_line(block : Block, step : Step) : Nil
      written = step.keyword ? [step.keyword.not_nil!] + step.tokens : step.tokens
      return old_schedule(block, written, step.line) if Schedule.old_line?(written)
      return if step.tokens.empty?
      return not_a_recipe(block, step.tokens, step.line) if Vocabulary.schedule_step?(step.tokens)
      step(block, step.values, step.names, step.line, step.skip)
    end

    private def old_schedule(block : Block, tokens : Array(Token), line : Int32) : Nil
      return not_a_recipe(block, tokens, line) unless block.kind.recipe?
      rule = raw(line).strip.lchop("When").strip
      add(line, tokens[0].start, tokens[-1].stop, "Write this schedule as \"#{Schedule::WORD} #{rule}\".")
    end

    private def not_a_recipe(block : Block, tokens : Array(Token), line : Int32) : Nil
      where = block.kind.verb? ? "A verb runs when it is called" : "A fence runs when it is run"
      what = tokens[0].text == Trigger::WORD ? "trigger" : "schedule"
      add(line, tokens[0].start, tokens[-1].stop, "#{where}; a #{what} belongs in a recipe note.")
    end
  end
end

require "./linter_head"
require "./linter_self"
require "./linter_steps"
require "./linter_find"
require "./linter_replace"
require "./linter_rows"
