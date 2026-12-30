module BurlRecipe
  class Linter
    # A step that calls a verb note: the call may not close a cycle, reach
    # one, nest deeper than `MAX_DEPTH`, or call a verb note with marks of
    # its own. A call to this note's own private verb stays in the note.
    private def calls(block : Block, sig : Signature, tokens : Array(Token), line : Int32) : Nil
      return if sig.origin.local?
      callee = sig.note_id || return
      # A verb that goes through lists calling itself is one of its clauses
      # calling another, which `#self_calls` checks clause by clause.
      return if callee == @note_id && list_verb?(sig.skeleton)
      start, stop = tokens[0].start, tokens[-1].stop
      if (own = @note_id) && (cycle = @graph.cycle(own)) && cycle[0].line == line
        rule = passes_the_rest?(line) ? "#{ONLY_ON_THE_REST[0...-1]}, and only directly." : "A verb may not reach itself."
        return add(line, start, stop, "Cycle: #{spell(cycle)}. #{rule}")
      end
      if @graph.reaches_cycle?(callee)
        ring = @graph.cycle(callee).try { |c| " (#{c.map { |h| title(h.verb) }.push(title(callee)).join(" -> ")})" }
        return add(line, start, stop, "#{title(callee)} reaches a cycle#{ring}, so this step cannot run.")
      end
      chain = own_name + @vocabulary.chain(callee)
      return add(line, start, stop, too_deep(chain)) if chain.size > MAX_DEPTH
      count = @vocabulary.verb_problems(callee)
      return if count.zero?
      add(line, start, stop, "#{title(callee)} has #{count == 1 ? "1 problem" : "#{count} problems"}, so this step cannot run.")
    end

    # The depth mark over the calls that stay in this note, to a private
    # verb or to another clause of its own. Run once every block is read,
    # since such a verb may be written below the step that calls it.
    private def local_depth : Nil
      @reads.each do |read|
        next unless in_note?(read) && read.signature.line != read.block
        chain = own_name + [read.signature.label] + under(read.signature.line)
        next unless chain.size > MAX_DEPTH
        stop = ([read.words.last[1]] + read.slots.map(&.[1].stop)).max
        add(read.line, read.words.first[0], stop, too_deep(chain))
      end
    end

    # The names on the longest chain of calls under the block on line
    # `block`: each private verb or clause of this note by its words, each
    # verb note called by its title. A block's call to itself goes on with
    # the rest of a list, which is no level deeper.
    def under(block : Int32, open = Set(Int32).new) : Array(String)
      if known = @under[block]?
        return known
      end
      open << block
      longest = [] of String
      @reads.each do |read|
        next unless read.block == block
        sig = read.signature
        chain = if in_note?(read)
                  next if open.includes?(sig.line)
                  [sig.label] + under(sig.line, open)
                else
                  callee = sig.note_id || next
                  @vocabulary.chain(callee)
                end
        longest = chain if chain.size > longest.size
      end
      open.delete(block)
      @under[block] = longest
    end

    # Whether `read` calls a block of this note.
    private def in_note?(read : StepRead) : Bool
      sig = read.signature
      sig.origin.local? || (!@note_id.nil? && sig.note_id == @note_id)
    end

    # A verb note is a level of its own above the calls its steps make.
    private def own_name : Array(String)
      own = @note_id
      own && @parsed.export.try(&.kind.verb?) ? [title(own)] : [] of String
    end

    private def too_deep(chain : Array(String)) : String
      "Verbs nest #{chain.size} deep from here (#{chain.join(" > ")}); the limit is #{MAX_DEPTH}."
    end

    # Whether the step on `line`, just read, hands another verb the rest of
    # a list its clause split: going on with the rest through another verb,
    # which only a direct call may do (SLICE RL8, *Lint text*).
    private def passes_the_rest?(line : Int32) : Bool
      read = @reads.last? || return false
      return false unless read.line == line
      block = @parsed.blocks.find(&.line.== read.block) || return false
      rests = clause_of(block).try { |sig| EmptyClause.rests(block, sig) } || return false
      read.slots.any? { |slot, token| slot.kind.set? && token.kind.word? && rests.includes?(token.text) }
    end

    private def spell(cycle : Array(Hop)) : String
      clauses = cycle.each_with_index.map do |hop, i|
        following = cycle[(i + 1) % cycle.size].verb
        where = i.zero? ? "here" : "#{title(hop.verb)}, line #{hop.line}"
        "#{title(hop.verb)} calls #{title(following)} (#{where})"
      end.to_a
      return clauses[0] if clauses.size == 1
      clauses[0...-1].join(", ") + ", and " + clauses[-1]
    end

    private def title(id : Int64) : String
      @vocabulary.verb_notes[id]?.try(&.title) || "note #{id}"
    end
  end

  class Vocabulary
    @verb_problems = {} of Int64 => Int32
    @chains = {} of Int64 => Array(String)

    # How many problems a verb note has, so a step calling it can say the
    # call cannot run. An information mark is no problem (a
    # shadowed verb, say), so it is not counted. A verb note seen again
    # while its own count is open counts one, which the cycle check
    # reports properly.
    def verb_problems(id : Int64) : Int32
      linted(id)
      @verb_problems[id]? || 0
    end

    # The names on the longest chain of calls from verb note `id` down, its
    # own first: from each of its public clauses, through its private verbs
    # and the verb notes they call.
    def chain(id : Int64) : Array(String)
      linted(id)
      @chains[id]? || ["note #{id}"]
    end

    # Lints verb note `id` once, for both answers. While it is open, one
    # seen again counts one problem and itself alone.
    private def linted(id : Int64) : Nil
      return if @verb_problems.has_key?(id)
      verb = @verb_notes[id]? || return
      @verb_problems[id] = 1
      @chains[id] = [verb.title]
      linter = Linter.new(@bodies[id], self, Graph.new(self), id, title: verb.title)
      @verb_problems[id] = linter.run.count { |p| !p.info }
      longest = verb.clauses.map { |clause| linter.under(clause.line) }.max_by?(&.size)
      @chains[id] = [verb.title] + (longest || [] of String)
    end
  end
end
