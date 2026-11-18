module Burl
  module Recipe
    # What the editor's completer offers while a step is typed (plan 430
    # slice 2, review 1483 items 1-5). The UI draws it; this decides it,
    # so a spec can read the offers without a window.
    module Complete
      # One verb offered at a step: the phrase, and the doc lines drawn
      # under the rows, each a `{label, text}` pair (the label muted).
      record Offer, phrase : Phrase, doc : Array({String, String})

      # The verbs a step starting with `query` can be, in the order the
      # completer lists them: this notebook's verbs first, then the
      # built-ins (Paul, review 1483 item 4: "This notebook's verbs
      # first, then built-ins"). Each group is in the registry search's
      # own order -- prefix, contains, letters in order, doc words, then
      # name -- and the built-ins are exactly `Verbs.matching`'s, so the
      # completer and `burl_verb_search` agree on them. A verb note's
      # rank is computed here the same way, because `Verbs.matching`
      # reads only the registry.
      def self.steps(query : String, vocabulary : Vocabulary) : Array(Offer)
        q = query.strip.downcase
        notebook = vocabulary.phrases.select(&.source.notebook?)
          .compact_map { |p| rank(p, vocabulary, q).try { |r| {r, p} } }
          .sort_by! { |r, p| {r, p.name} }.map(&.[1])
        built = Verbs.matching(query, Verbs::SearchMode::Loose).compact_map do |match|
          vocabulary.phrases.find { |p| p.spec.try(&.name) == match.verb.verb_spec.name }
        end
        (notebook + built).map { |p| Offer.new(p, doc(p, vocabulary)) }
      end

      private def self.rank(phrase : Phrase, vocabulary : Vocabulary, q : String) : Int32?
        keys = {phrase.name.downcase, phrase.pattern.downcase}
        return 0 if keys.any?(&.starts_with?(q))
        return 1 if keys.any?(&.includes?(q))
        return 2 if keys.any? { |key| in_order?(q, key) }
        words = q.split
        text = doc(phrase, vocabulary).map { |l, t| "#{l} #{t}" }.join(' ').downcase
        return 3 if !words.empty? && words.all? { |word| text.includes?(word) }
        nil
      end

      private def self.in_order?(q : String, key : String) : Bool
        at = 0
        q.each_char do |char|
          found = key.index(char, at) || return false
          at = found + 1
        end
        true
      end

      # The lines under the rows for `phrase`: what it does, each slot's
      # kind and meaning, and for a built-in what it writes and what its
      # preview lists; for a verb note, where the doc was read.
      def self.doc(phrase : Phrase, vocabulary : Vocabulary) : Array({String, String})
        if spec = phrase.spec
          lines = [{"", spec.doc.summary}]
          spec.params.each { |param| lines << {param.name, "#{param.kind.to_s.downcase}. #{param.description}"} }
          lines << {"Writes", spec.doc.writes}
          lines << {"Preview", spec.doc.preview}
          return lines
        end
        verb = phrase.note_id.try { |id| vocabulary.verb_notes[id]? }
        text = verb.try(&.doc.doc_text) || {} of String => String
        lines = [{"", text["Doc"]? || "(no Doc: line)"}]
        phrase.slots.each { |slot| lines << {slot.name, "#{slot.kind.to_s.downcase}. #{text[slot.name]? || ""}".strip} }
        lines << {"Doc from", "the Doc: line of the verb note #{phrase.name}."}
        lines
      end

      # The names bound before line `row` (0-based) of `body` read as
      # `format`, with their kinds and lines: what a slot offers first.
      # A fence is read from its own first line.
      def self.bindings(body : String, format : String, row : Int32, vocabulary : Vocabulary,
                        note_id : Int64? = nil) : Hash(String, Linter::Binding)
        lines = body.split('\n')
        doc = if format == FORMAT
                Document.new(lines[0...row])
              else
                fence = Recipe.fences(body).find { |d| d.first <= row + 1 <= d.first + d.lines.size }
                return {} of String => Linter::Binding unless fence
                Document.new(fence.lines[0...(row + 1 - fence.first)], fence.first, Mode::Fence)
              end
        linter = Linter.new(doc, vocabulary, Graph.new(vocabulary), note_id)
        linter.run
        linter.bindings
      end

      # Whether line `row` of `body` is a place a step is written: a line
      # of a recipe note after its header and doc lines, or a line inside
      # a ```recipe fence of a markdown note.
      def self.step_line?(body : String, format : String, row : Int32) : Bool
        lines = body.split('\n')
        if format == FORMAT
          return false if row.zero?
          doc = Document.new(lines)
          !doc.doc_lines.values.includes?(row + 1)
        else
          Recipe.fences(body).any? { |d| d.first <= row + 1 < d.first + d.lines.size }
        end
      end
    end
  end
end
