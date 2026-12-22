module BurlRecipe
  class Linter
    # A verb's calls to itself, clause by clause (SLICE RL8, *Lint text*,
    # ruled with REVIEW 2468 items 2 and 3). A clause for a list may call
    # itself with the rest of its own list, the last name of a split such
    # as `Decompose items as task and others`: each call gets a shorter
    # list, so the calls end. A clause for a list may call the clause for
    # one item. Every other call a verb makes to itself that leads back to
    # the clause it is written in is marked, and the recipe does not run:
    #
    #     File calls itself with items, the same list, so it would never end. Go on with the rest: File others into dest.
    #     Cycle: File (one task) calls File (tasks) here, and File (tasks) calls File (one task) (line 13). A verb ...
    #
    # The clauses of one verb live in the note that writes it (ADR-0064,
    # ruling 3), so this reads the note's own steps, with the clause the
    # linter chose for each by its values' kinds.
    private def self_calls : Nil
      blocks = @parsed.blocks.select(&.kind.verb?).to_h { |b| {b.line, b} }
      heads = {} of Int32 => Signature
      blocks.each { |line, block| clause_of(block).try { |sig| heads[line] = sig } }
      own = @reads.select { |r| self_call?(r, heads) }
      return if own.empty?
      allowed = own.select { |r| on_the_rest?(r, blocks) }
      edges = Hash(Int32, Array({Int32, Int32})).new { |h, k| h[k] = [] of {Int32, Int32} }
      (own - allowed).each { |r| edges[r.block] << {r.signature.line, r.line} }
      # A list gone through comes to its end, the clause for an empty list.
      allowed.each do |read|
        kinds = read.signature.slots.select(&.kind.set?).map(&.kind)
        ending = heads.find { |_, sig| sig.slots.any?(&.empty) && sig.slots.select(&.kind.set?).map(&.kind) == kinds }
        edges[read.block] << {ending[0], read.line} if ending
      end
      (own - allowed).each do |read|
        text = self_call_mark(read, heads, blocks, edges) || next
        # The whole step, as the mark on a call that closes a cycle
        # between verb notes underlines it.
        stop = ([read.words.last[1]] + read.slots.map(&.[1].stop)).max
        add(read.line, read.words.first[0], stop, text)
      end
    end

    # A `Verb:` block's pattern, or nil for one that does not read (its
    # own mark says why).
    private def clause_of(block : Block) : Signature?
      Signature.new(block.head, "", nil, Origin::Local, line: block.line)
    rescue BadPattern
      nil
    end

    # Whether `read` calls the verb whose clause it is written in, and that
    # verb goes through lists: one of its clauses takes a list. A verb with
    # no such clause keeps the cycle marks it always had.
    private def same_verb?(read : StepRead) : Bool
      block = @parsed.blocks.find(&.line.== read.block) || return false
      caller = block.kind.verb? ? clause_of(block) : nil
      !caller.nil? && caller.skeleton == read.signature.skeleton && list_verb?(caller.skeleton)
    end

    # Whether this note writes a clause for a list of the verb `skeleton`.
    private def list_verb?(skeleton : String) : Bool
      @parsed.blocks.any? do |block|
        next false unless block.kind.verb?
        sig = clause_of(block)
        !sig.nil? && sig.skeleton == skeleton && list_clause?(sig)
      end
    end

    # Whether `read` is a call from one of a verb's clauses to a clause of
    # the same verb written in this note.
    private def self_call?(read : StepRead, heads : Hash(Int32, Signature)) : Bool
      caller = heads[read.block]? || return false
      sig = read.signature
      return false unless sig.skeleton == caller.skeleton && list_verb?(caller.skeleton)
      sig.origin.local? || (!@note_id.nil? && sig.note_id == @note_id)
    end

    # Whether `read` is a clause for a list calling itself with the rest of
    # its own list: the last name of a split of it (`EmptyClause.rests`).
    private def on_the_rest?(read : StepRead, blocks : Hash(Int32, Block)) : Bool
      return false unless read.block == read.signature.line
      block = blocks[read.block]? || return false
      rests = clause_of(block).try { |sig| EmptyClause.rests(block, sig) } || return false
      read.slots.any? { |slot, token| slot.kind.set? && !slot.empty && token.kind.word? && rests.includes?(token.text) }
    end

    # The mark on a call a verb makes to itself, or nil when the call does
    # not lead back to the clause it is written in.
    private def self_call_mark(read : StepRead, heads : Hash(Int32, Signature), blocks : Hash(Int32, Block),
                               edges : Hash(Int32, Array({Int32, Int32}))) : String?
      from = heads[read.block]
      to = read.signature
      verb = from.label
      if read.block == to.line
        return whole_list(read, from, blocks[read.block]) if list_clause?(from)
        return "Cycle: #{verb} (#{clause_word(from)}) calls itself here. #{ONLY_ON_THE_REST}"
      end
      # A clause for a list calling the clause for one item goes down a
      # level, as the list's own steps do.
      return nil if list_clause?(from) && !list_clause?(to)
      back = path_back(to.line, read.block, edges) || return nil
      hops = ["#{verb} (#{clause_word(from)}) calls #{verb} (#{clause_word(to)}) here"]
      at = to.line
      back.each do |(target, line)|
        hops << "#{verb} (#{clause_word(heads[at])}) calls #{verb} (#{clause_word(heads[target])}) (line #{line})"
        at = target
      end
      "Cycle: #{hops[0...-1].join(", ")}, and #{hops[-1]}. #{ONLY_ON_THE_REST}"
    end

    ONLY_ON_THE_REST = "A verb may call itself only to go on with the rest of a list."

    # A clause for a list calling itself with that same list, or with any
    # list that is not the rest of it.
    private def whole_list(read : StepRead, sig : Signature, block : Block) : String
      list = sig.slots.find { |s| s.kind.set? && !s.empty }.try(&.name) || ""
      found = read.slots.find { |s, t| s.kind.set? && t.kind.word? && t.text == list }
      return "Cycle: #{sig.label} (#{clause_word(sig)}) calls itself here. #{ONLY_ON_THE_REST}" unless found
      token = found[1]
      text = "#{sig.label} calls itself with #{list}, the same list, so it would never end."
      rest = EmptyClause.rests(block, sig).first? || return text
      line = raw(read.line)
      fixed = (line[0, token.start] + rest + line[token.stop..]).strip
      "#{text} Go on with the rest: #{fixed}."
    end

    # The hops from clause `from` back to clause `to`, each the clause it
    # reaches and the line of the call, or nil when none leads there.
    private def path_back(from : Int32, to : Int32, edges : Hash(Int32, Array({Int32, Int32}))) : Array({Int32, Int32})?
      back = {} of Int32 => {Int32, Int32}
      queue = Deque{from}
      seen = Set{from}
      until queue.empty?
        at = queue.shift
        (edges[at]? || [] of {Int32, Int32}).each do |(target, line)|
          next if seen.includes?(target)
          seen << target
          back[target] = {at, line}
          return hops_to(back, from, target) if target == to
          queue << target
        end
      end
      nil
    end

    private def hops_to(back : Hash(Int32, {Int32, Int32}), from : Int32, to : Int32) : Array({Int32, Int32})
      out = [] of {Int32, Int32}
      at = to
      until at == from
        source, line = back[at]
        out.unshift({at, line})
        at = source
      end
      out
    end

    # Whether a clause takes a list: a slot of a list kind not written
    # `no <kind>`.
    private def list_clause?(sig : Signature) : Bool
      sig.slots.any? { |s| s.kind.set? && !s.empty }
    end

    # How a mark names a clause: by the kind its first slot takes, as the
    # VERB bar's clause picker does ("one task", "tasks", "no tasks").
    private def clause_word(sig : Signature) : String
      slot = sig.slots.first? || return "no slots"
      word = slot.kind.to_s.downcase
      return "no #{word}" if slot.empty
      slot.kind.set? || slot.kind.text? || slot.kind.date? ? word : "one #{word}"
    end
  end
end
