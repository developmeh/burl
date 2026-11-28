module Burl
  module Recipe
    # One step that reads as exactly one verb: its note line (1-based),
    # the verb, and the columns of the verb's own words in that line,
    # half-open, one pair per literal word of the pattern. The values in
    # the slots are not among them: a step is drawn with the verb's words
    # in the verb ink and its values in their own look (plan 430,
    # VERBLINKS review item 1, VL-A).
    record StepRead, line : Int32, phrase : Phrase, words : Array({Int32, Int32})

    # What a body calls, for the context pane's CALLS: each verb note
    # once, then each built-in once, both in first-use order (frame
    # VL-02).
    record CallList, verbs : Array(Int64), built_ins : Array(Phrase)

    # The documents a body holds steps in: the whole body for a recipe
    # note, each ```recipe fence for a markdown note, none otherwise.
    def self.documents(body : String, format : String) : Array(Document)
      case format
      when FORMAT     then [Document.new(body.split('\n'))]
      when "markdown" then fences(body)
      else                 [] of Document
      end
    end

    # Every step of `body` that reads as exactly one verb. A line no verb
    # reads, an ambiguous one and a `Schedule:`/`Skip if missed` line are left
    # out: the linter marks the first two, and a schedule calls nothing.
    # So CALLS lists only calls that resolve (review item 3).
    def self.step_reads(body : String, format : String, vocabulary : Vocabulary) : Array(StepRead)
      documents(body, format).flat_map { |doc| step_reads(doc, vocabulary) }
    end

    def self.step_reads(doc : Document, vocabulary : Vocabulary) : Array(StepRead)
      doc.body_lines.compact_map do |i|
        tokens, _ = Vocabulary.split_binding(doc.text(i))
        next if tokens.empty? || Schedule.line?(tokens)
        matches = vocabulary.best(tokens)
        next unless matches.size == 1
        phrase = matches[0][0]
        words = phrase.elements.each_with_index.compact_map do |element, k|
          {tokens[k].start, tokens[k].stop} if element.is_a?(String)
        end.to_a
        StepRead.new(doc.number(i), phrase, words)
      end
    end

    # A read's words as underline runs: words with only spaces between
    # them join, so "Archive both" is one run and one unbroken rule.
    def self.word_runs(line : String, words : Array({Int32, Int32})) : Array({Int32, Int32})
      runs = [] of {Int32, Int32}
      words.each do |(start, stop)|
        last = runs.last?
        if last && line[last[1]...start].blank?
          runs[-1] = {last[0], stop}
        else
          runs << {start, stop}
        end
      end
      runs
    end

    def self.call_list(reads : Array(StepRead)) : CallList
      verbs = [] of Int64
      built_ins = [] of Phrase
      reads.each do |read|
        if id = read.phrase.note_id
          verbs << id unless verbs.includes?(id)
        elsif built_ins.none? { |p| p.spec == read.phrase.spec }
          built_ins << read.phrase
        end
      end
      CallList.new(verbs, built_ins)
    end

    # The live recipe-kind notes, other than verb note `id`, with a step
    # that calls it, sorted by title, each with whether it is itself a
    # verb note. A markdown note's fence is not listed: USED BY names
    # recipes and verbs (frame VL-03), and a fence is neither.
    def self.callers(notes : Notes, vocabulary : Vocabulary, id : Int64) : Array({Note, Bool})
      found = notes.all.select do |note|
        note.format == FORMAT && !note.archived? && note.id != id &&
          step_reads(note.body, FORMAT, vocabulary).any? { |read| read.phrase.note_id == id }
      end
      found.sort_by! { |note| {note.title.downcase, note.id} }
      found.map { |note| {note, verb_body?(note.body)} }
    end
  end
end
