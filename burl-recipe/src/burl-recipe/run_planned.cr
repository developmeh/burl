module BurlRecipe
  class Run
    # Steps from `reads`, each call planned with the steps it runs under
    # it: a private verb's from its own block in the note (`all`, whose
    # text is `body`), a verb note's from the clause the linter chose. The
    # linter refuses a cycle and a chain deeper than `MAX_DEPTH`, so a
    # recipe that may run ends here. Planning stops a level past that limit
    # as well, leaving the deepest call's steps unplanned, so a call that
    # loops cannot plan forever if a mark is ever missed. `list` is the
    # call to a clause for a list whose steps these are, if any: in it, the
    # call on the rest plans no deeper (`ListCall`). `made` counts the
    # steps, and past `PLANNED_STEPS` no call is planned further.
    def self.planned(reads : Array(StepRead), all : Array(StepRead), vocabulary : Vocabulary,
                     own : Int64?, depth : Int32 = 0, body : String? = nil, list : ListCall? = nil,
                     made : Planning = Planning.new) : Array(Step)
      made.recipe ||= own
      reads.map do |read|
        made.count
        sig = read.signature
        names = read.names.map(&.text)
        # Destructure always names cells or parts, even one.
        cells = sig.origin.built_in? && TaskSets::DESTRUCTURES.includes?(sig.name)
        bind = names.size == 1 && !cells ? names[0] : nil
        split = names.size > 1 || cells ? names : [] of String
        case sig.origin
        in .local?
          note = own || 0_i64
          callee = {all, body, note}
          planned_call(read, sig, bind, split, note, sig.label, callee, vocabulary, depth, list, sig.line, made)
        in .notebook?
          id = sig.note_id || 0_i64
          title = vocabulary.verb_notes[id]?.try(&.title) || sig.name
          text = vocabulary.body(id)
          reads_of = made.reads(id, text, vocabulary)
          planned_call(read, sig, bind, split, id, title, {reads_of, text, id}, vocabulary, depth, list, nil, made)
        in .built_in?
          Step.new(read.line, sig, read.slots, bind, split: split, skip: read.skip, recipe: made.recipe, tokens: read.tokens)
        end
      end
    end

    # `steps`, those of burl's own verb that an `or skip` step calls: each
    # that could skip does.
    private def self.skipping(steps : Array(Step)) : Array(Step)
      steps.map do |step|
        next step unless step.signature.skippable?
        step.copy_with(skip: true, inner: skipping(step.inner))
      end
    end

    # A call to a verb, planned with the steps of the clause it calls.
    # `callee` is that verb's note: its steps as read, its text and its id.
    private def self.planned_call(read : StepRead, sig : Signature, bind : String?, split : Array(String),
                                  note : Int64, title : String, callee : {Array(StepRead), String?, Int64},
                                  vocabulary : Vocabulary, depth : Int32, list : ListCall?, local : Int32?,
                                  made : Planning) : Step
      all, text, id = callee
      if list && sig.line == list.line && on_the_rest?(read, list)
        return Step.new(read.line, sig, read.slots, bind, note, title, local_line: local, split: split, list: list, rest: true, tokens: read.tokens)
      end
      if depth >= MAX_DEPTH || made.over?
        cut = made.over? ? TOO_MANY_STEPS : "Verbs nest more than #{MAX_DEPTH} deep here; the limit is #{MAX_DEPTH}."
        return Step.new(read.line, sig, read.slots, bind, note, title, local_line: local, split: split, cut: cut, tokens: read.tokens)
      end
      at = sig.line
      clause_reads = all.select(&.block.== at)
      found = text.try { |t| EmptyClause.list_clause(Parser.note(t).blocks, at) }
      unless found
        inner = planned(clause_reads, all, vocabulary, id, depth + 1, text, made: made)
        inner = skipping(inner) if read.skip
        return Step.new(read.line, sig, read.slots, bind, note, title, inner, local_line: local, split: split, skip: read.skip, tokens: read.tokens)
      end
      empty_at, slot, rests = found
      call = ListCall.new(at, slot, rests)
      call.inner = planned(clause_reads, all, vocabulary, id, depth + 1, text, call, made)
      call.empty = planned(all.select(&.block.== empty_at), all, vocabulary, id, depth + 1, text, made: made)
      if read.skip
        call.inner = skipping(call.inner)
        call.empty = skipping(call.empty)
      end
      Step.new(read.line, sig, read.slots, bind, note, title, call.inner, local_line: local, split: split, list: call, skip: read.skip, tokens: read.tokens)
    end

    # Whether `read`, in a clause for a list, gives that clause the rest of
    # its own list.
    private def self.on_the_rest?(read : StepRead, list : ListCall) : Bool
      read.slots.any? { |slot, token| slot.name == list.slot && token.kind.word? && list.rests.includes?(token.text) }
    end

    # Verb note `id`'s steps: those of the clause written at `block`, or
    # of its first block, each call planned with its own steps under it.
    def self.verb_steps(vocabulary : Vocabulary, id : Int64, block : Int32? = nil, depth : Int32 = 0) : Array(Step)
      body = vocabulary.body(id) || return [] of Step
      reads = Calls.step_reads(body, vocabulary, id)
      at = block || Parser.note(body).export.try(&.line) || 0
      planned(reads.select(&.block.== at), reads, vocabulary, id, depth, body)
    end
  end
end
