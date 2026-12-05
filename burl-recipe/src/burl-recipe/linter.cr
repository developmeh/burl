module BurlRecipe
  # The marks on a recipe note, or on one ```recipe fence, with a reason a
  # person can act on (plan 430, slice 2; ADR-0064, slice RL2). It reads
  # the parser's IR once: the parser's own problems, then each block's
  # header, meta lines and steps, which verb each step calls and with
  # which values, and the names each step binds.
  class Linter
    DATE_WORDS = %w[today yesterday tomorrow]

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
    # The fields of the rows the step being read is given (RL4).
    @fields : Array(String)? = [] of String
    @parsed : NoteModule
    @lines : Array(String)
    @first : Int32
    @locals : Array(Signature)

    # `text` is a recipe note's body, or a fence's lines joined, whose
    # first line is note line `first`; `fence` says which.
    def initialize(text : String, @vocabulary : Vocabulary, @graph : Graph,
                   @note_id : Int64? = nil, @fence = false, @first = 1, title = "")
      @lines = text.split('\n')
      @parsed = @fence ? Parser.fence(@lines, @first) : Parser.note(text)
      @locals = @fence ? [] of Signature : Vocabulary.private_clauses(@parsed, title, @note_id)
    end

    def run : Array(Problem)
      @problems.concat(@parsed.problems)
      headless if !@fence && !@parsed.blocks.first?.try { |b| !b.kind.headless? }
      @parsed.blocks.each { |block| block(block) }
      local_cycles
      @problems.sort_by! { |p| {p.line, p.start} }
    end

    # A call to one of this note's private verbs that leads back to the
    # block it is written in, directly or through other private verbs. A
    # verb may not reach itself, here as across notes, and the runner
    # would otherwise plan it forever.
    private def local_cycles : Nil
      calls = @reads.select(&.signature.origin.local?)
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
      end
      return if block.kind.example? || block.kind.background?
      lines = block.lines
      lines.each { |line| line(block, line) }
    end

    private def line(block : Block, line : Line) : Nil
      case line
      in Meta then meta(block, line)
      in Step then step_line(block, line)
      in Sample, RunLine, Expect
        nil # examples are run and checked in a later slice (RL7)
      end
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
      when "Skip if", "Only if"
        condition(block, meta.key, tokens, meta.line)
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
      end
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
      step(block, step.values, step.binding, step.line)
    end

    private def old_schedule(block : Block, tokens : Array(Token), line : Int32) : Nil
      return not_a_recipe(block, tokens, line) unless block.kind.recipe?
      rule = raw(line).strip.lchop("When").strip
      add(line, tokens[0].start, tokens[-1].stop, "Write this schedule as \"#{Schedule::WORD} #{rule}\".")
    end

    private def not_a_recipe(block : Block, tokens : Array(Token), line : Int32) : Nil
      where = block.kind.verb? ? "A verb runs when it is called" : "A fence runs when it is run"
      add(line, tokens[0].start, tokens[-1].stop, "#{where}; a schedule belongs in a recipe note.")
    end
  end
end

require "./linter_head"
require "./linter_steps"
