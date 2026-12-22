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
      chain = @graph.chain(callee)
      chain = [own] + chain if (own = @note_id) && @parsed.export.try(&.kind.verb?)
      if chain.size > MAX_DEPTH
        return add(line, start, stop,
          "Verbs nest #{chain.size} deep from here (#{chain.map { |id| title(id) }.join(" > ")}); the limit is #{MAX_DEPTH}.")
      end
      count = @vocabulary.verb_problems(callee)
      return if count.zero?
      add(line, start, stop, "#{title(callee)} has #{count == 1 ? "1 problem" : "#{count} problems"}, so this step cannot run.")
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
    @archives = {} of Int64 => Bool

    # How many problems a verb note has, so a step calling it can say the
    # call cannot run. An information mark is no problem (the archive
    # note, a shadowed verb), so it is not counted. A verb note seen again
    # while its own count is open counts one, which the cycle check
    # reports properly.
    def verb_problems(id : Int64) : Int32
      if count = @verb_problems[id]?
        return count
      end
      verb = @verb_notes[id]? || return 0
      @verb_problems[id] = 1
      @verb_problems[id] = Linter.new(@bodies[id], self, Graph.new(self), id, title: verb.title).run.count { |p| !p.info }
    end

    # Whether verb note `id` archives a note: a step of its own is Archive,
    # or calls a verb note that archives, at any depth (plan 430 backlog
    # (h)). A verb note seen again while its own answer is open answers
    # false; a cycle is marked as a problem on its own.
    def archives?(id : Int64) : Bool
      found = @archives[id]?
      return found unless found.nil?
      @archives[id] = false
      return false unless @verb_notes[id]?
      reads = Calls.step_reads(@bodies[id], self, id)
      @archives[id] = reads.any? do |read|
        sig = read.signature
        (sig.name == Linter::ARCHIVE && sig.origin.built_in?) ||
          ((callee = sig.note_id) && !sig.origin.local? && callee != id && archives?(callee)) || false
      end
    end
  end
end
