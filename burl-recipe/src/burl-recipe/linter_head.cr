module BurlRecipe
  class Linter
    # A `Verb:` header: its pattern reads, it starts with a word, it takes
    # no built-in's name, and a `Doc:` line and one line per slot follow.
    # Its slots are bound for the steps under it.
    private def verb_head(block : Block) : Nil
      at, text = block.head_at, block.head
      sig = begin
        Signature.new(text, "", nil, Origin::Notebook, @note_id, block.line)
      rescue ex : BadPattern
        return add(block.line, at, at + text.size, "This pattern does not read: #{ex.message}.")
      end
      name_stop = at + sig.label.size
      if text.empty? || sig.literal_count.zero?
        return add(block.line, at, at + text.size, "A verb's pattern starts with a word, as in \"Tidy {folder: note}\".")
      end
      public_clause?(sig, block) ? shadow(sig, block, name_stop) : private_twin(sig, block, name_stop)
      doc_lines(sig, block, name_stop)
      sig.slots.each { |slot| @bindings[slot.name] = Binding.new(slot.kind, block.line, slot: true) }
    end

    # Whether `block` is one of this note's public clauses: its first
    # block, or a later `Verb:` with the first block's words (ADR-0064,
    # ruling 3), as `Vocabulary.public_clauses` counts them. Linted as a
    # private verb, a later clause would be compared with the note's own
    # clauses and marked as standing in for its own note.
    private def public_clause?(sig : Signature, block : Block) : Bool
      export = @parsed.export || return false
      return true if block == export
      return false unless export.kind.verb?
      first = Signature.new(export.head, "", nil, Origin::Notebook, @note_id, export.line)
      first.skeleton == sig.skeleton
    rescue BadPattern
      false
    end

    # A note's exported verb reads apart from every other public verb. Its
    # own later clauses share its words on purpose (ADR-0064, ruling 3).
    private def shadow(sig : Signature, block : Block, stop : Int32) : Nil
      # burl's own verbs go on with the host's step for one item, whose
      # words they share on purpose (`Stdlib`, RL8 unit 4b1).
      return if Stdlib.own?(@note_id)
      # burl's step has a signature for each kind it takes; one mark says it.
      taken = false
      @vocabulary.signatures.each do |other|
        next unless other.words_taken_by?(sig)
        next if other.note_id && other.note_id == @note_id
        if other.origin.built_in? || other.burl_own?
          add(block.line, block.head_at, stop, "A verb may not take a built-in's name: #{other.pattern} is burl's own (#{other.name}). Rename this verb.") unless taken
          taken = true
        else
          add(block.line, block.head_at, stop, "The verb note \"#{other.name}\" reads the same (#{other.pattern}), so a step could not tell them apart.")
        end
      end
    end

    # A private verb may shadow a public verb note, which wins inside this
    # note (ADR-0064, section 1), but never a built-in; and two private
    # verbs with the same words and the same kinds cannot be told apart.
    private def private_twin(sig : Signature, block : Block, stop : Int32) : Nil
      taken = false
      @vocabulary.signatures.each do |other|
        next unless other.words_taken_by?(sig)
        if other.origin.built_in? || other.burl_own?
          add(block.line, block.head_at, stop, "A verb may not take a built-in's name: #{other.pattern} is burl's own (#{other.name}). Rename this verb.") unless taken
          taken = true
        elsif other.origin.notebook?
          shadows(sig, other, block, stop)
        end
      end
      @locals.each do |other|
        next if other.line >= block.line || other.skeleton != sig.skeleton
        # A clause for an empty list (`{items: no tasks}`) is told apart from
        # the clause for the list by its `no` (RL8).
        next unless other.slots.map { |s| {s.kind, s.empty} } == sig.slots.map { |s| {s.kind, s.empty} }
        add(block.line, block.head_at, stop, "This verb reads the same as line #{other.line}'s, with the same kinds. Give one of them other words or other kinds.")
      end
    end

    # A private verb with a public verb note's words wins inside this note
    # (ADR-0064, section 1). The information mark says so where the verb
    # is written, and names where the public one lives (Paul, REVIEW 2114
    # item 2, frame rl2-03). It is not a problem: it is not counted and the
    # recipe still runs.
    private def shadows(sig : Signature, other : Signature, block : Block, stop : Int32) : Nil
      place = other.note_id.try { |id| @vocabulary.places[id]? }
      elsewhere = place ? "#{other.name} under #{place}" : "the verb note #{other.name}"
      @problems << Problem.new(block.line, block.head_at, stop,
        "This note's own #{sig.label} is used here, in place of #{elsewhere}", info: true)
    end

    private def doc_lines(sig : Signature, block : Block, stop : Int32) : Nil
      keys = block.lines.compact_map { |l| l.as?(Meta).try(&.key) }
      unless keys.includes?("Doc")
        add(block.line, block.head_at, stop, "A verb note needs a \"Doc:\" line under its Verb: line, saying what it does.")
      end
      sig.slots.each do |slot|
        next if keys.includes?(slot.name)
        add(block.line, block.head_at, stop, "{#{slot.name}} needs a line under the Doc: line saying what it means: \"#{slot.name}: ...\".")
      end
    end
  end
end
