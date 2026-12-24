module Burl
  module Recipe
    # What the editor's completer offers while a step is typed (plan 430
    # slice 2, review 1483 items 1-5). The UI draws it; this decides it,
    # so a spec can read the offers without a window.
    module Complete
      # One verb offered at a step: the signature it would call, and the
      # doc lines drawn under the rows, each a `{label, text}` pair (the
      # label muted). `local_line` is the `Verb:` line of one of this
      # note's own verbs; `shadowed` marks a public verb note one of them
      # shadows, which is listed but never inserted (REVIEW 2127, frames
      # rc-02 and rc-04).
      # `this_line` marks the step a written line already reads, first in a
      # list reopened on that line (RL8 unit 7, frame u7-01).
      record Offer, signature : BurlRecipe::Signature, doc : Array({String, String}), local_line : Int32? = nil,
        shadowed : Bool = false, this_line : Bool = false

      # The verbs a step starting with `query` can be, in the order the
      # completer lists them: this note's own verbs first, then this
      # notebook's, then the built-ins (Paul, review 1483 item 4 and
      # REVIEW 2127 item 1). Each group is in the registry search's
      # own order -- prefix, contains, letters in order, doc words, then
      # name -- and the built-ins are exactly `Verbs.matching`'s, so the
      # completer and `burl_verb_search` agree on them. A verb note's
      # rank is computed here the same way, because `Verbs.matching`
      # reads only the registry. A verb note is offered once, by its
      # first clause.
      #
      # `body` is the recipe note's text, with the caret on 0-based `row`:
      # its own verbs are offered, except the one whose block holds the
      # caret, where a call would loop. Without it (a fence) none are.
      def self.steps(query : String, vocabulary : Vocabulary, body : String? = nil, row : Int32? = nil,
                     note_id : Int64? = nil) : Array(Offer)
        q = query.strip.downcase
        library = vocabulary.library
        own = body ? own_offers(body, row, note_id, q) : [] of Offer
        hidden = own.map(&.signature.skeleton).to_set
        notebook = library.signatures.select { |s| s.origin.notebook? && !s.burl_own? }.uniq!(&.note_id)
          .compact_map { |s| d = doc(s, vocabulary); rank(s, d, q).try { |r| {r, s, d} } }
          .sort_by! { |r, s, _| {r, name_of(s)} }
          .map { |_, s, d| Offer.new(s, d, shadowed: hidden.includes?(s.skeleton)) }
        built = Verbs.matching(query, Verbs::SearchMode::Loose).compact_map do |match|
          library.signatures.find { |s| s.origin.built_in? && s.name == match.verb.verb_spec.name }.try { |s| {match.rank, s} }
        end
        own + notebook + one_per_family(built).map { |s| Offer.new(s, family_doc(s, doc(s, vocabulary))) } +
          burl_offers(library, vocabulary, q) + reader_offers(library, q)
      end

      # A family: steps the list shows as one row (RL8 unit 6,
      # burl-coordinator), where its best-ranked member stands, showing that
      # member, or `shown` when several rank alike. A step typed with any
      # member's words still reads as that member; only the list is shorter.
      record Family, key : String, shown : String

      # burl's own Move tasks from, without and with matching.
      MOVE_FROM = Family.new("move_tasks_from", "Move tasks from")

      # Add a row and Add rows, and the same to a named table (RL9a).
      ADD_ROW  = Family.new("add_row", "rows.add_one")
      ADD_ROWS = Family.new("add_rows", "Add rows")

      # Every wording of Add text.
      ADD_TEXT = Family.new(Verbs::TextAdd::FAMILY, Verbs::TextAdd::SHOWN)

      # Every wording of Replace.
      REPLACE = Family.new(Verbs::TextReplace::FAMILY, Verbs::TextReplace::SHOWN)

      # Set and Clear of a task's field or a row's cell, and burl's own of a list.
      SET_LIST   = Family.new("set_list", "Set due")
      CLEAR_LIST = Family.new("clear_list", "Clear due")

      # Every form of Delete, and burl's own of a list.
      DELETE      = Family.new("delete.", "delete.place")
      DELETE_LIST = Family.new("delete_list", "Delete")

      # Move, of tasks and of one, to a heading and before a task.
      MOVE_TASKS = Family.new(Verbs::TasksPlace::FAMILY, Verbs::TasksPlace::SHOWN)

      DELETE_SUMMARY = "Takes a thing or each thing of a list away, or empties it with text of. A note goes to Deleted."

      # The family `sig` belongs to: the five `Make <format> note` built-ins,
      # named by their registry names; the wordings of `Add text` and of
      # `Replace`; burl's own two `Move tasks from`, by their ids; Add a row
      # and Add rows to a named table (RL9a); Set and Clear, of a task's field
      # or a row's cell; Move of tasks to a place; and Delete; nil for any other step.
      def self.family(sig : BurlRecipe::Signature) : Family?
        return Family.new(Verbs::NoteMake::FAMILY, Verbs::NoteMake::SHOWN) if sig.origin.built_in? && Verbs::NoteMake.family?(sig.name)
        return MOVE_FROM if {BurlRecipe::Stdlib::MOVE_FROM, BurlRecipe::Stdlib::MOVE_MATCHING}.includes?(sig.note_id)
        return ADD_TEXT if sig.origin.built_in? && Verbs::TextAdd.family?(sig.name)
        return REPLACE if sig.origin.built_in? && Verbs::TextReplace.family?(sig.name)
        return ADD_ROWS if BurlRecipe::Stdlib::ADDS_ROWS.includes?(sig.note_id)
        return SET_LIST if BurlRecipe::Stdlib::SETS.includes?(sig.note_id)
        return CLEAR_LIST if BurlRecipe::Stdlib::CLEARS.includes?(sig.note_id)
        return DELETE_LIST if BurlRecipe::Stdlib::DELETES.values.includes?(sig.note_id)
        return MOVE_TASKS if sig.origin.built_in? && Verbs::TasksPlace::NAMES.includes?(sig.name)
        return DELETE if sig.origin.built_in? && sig.name.starts_with?(DELETE.key)
        if sig.origin.built_in? && (start = Verbs::TaskSet.family(sig.name))
          return Family.new(start, Verbs::TaskSet::SHOWN[start])
        end
        ADD_ROW if sig.origin.built_in? && sig.name.starts_with?("rows.add_")
      end

      # Ranked steps, best first, with each family's members made one row,
      # in the place its best-ranked member has.
      private def self.one_per_family(ranked : Array({Int32, BurlRecipe::Signature})) : Array(BurlRecipe::Signature)
        best = {} of String => {Int32, BurlRecipe::Signature}
        order = [] of String
        ranked.each do |rank, sig|
          group = family(sig)
          key = group.try(&.key) || "#{sig.note_id}:#{sig.name}:#{sig.pattern}"
          if held = best[key]?
            best[key] = {rank, sig} if rank < held[0] || (rank == held[0] && group && sig.name == group.shown && held[1].name != group.shown)
          else
            best[key] = {rank, sig}
            order << key
          end
        end
        order.map { |key| best[key][1] }
      end

      # A family's row says every member in its Doc line, when the family has
      # one summary for them all.
      private def self.family_doc(sig : BurlRecipe::Signature, lines : Array({String, String})) : Array({String, String})
        summary = if Verbs::NoteMake.family?(sig.name)
                    Verbs::NoteMake::FAMILY_SUMMARY
                  elsif Verbs::TextAdd.family?(sig.name)
                    Verbs::TextAdd::FAMILY_SUMMARY
                  elsif Verbs::TextReplace.family?(sig.name)
                    Verbs::TextReplace::FAMILY_SUMMARY
                  elsif start = Verbs::TaskSet.family(sig.name)
                    Verbs::TaskSet::SUMMARY[start]
                  elsif family(sig) == MOVE_TASKS
                    Verbs::TasksPlace::FAMILY_SUMMARY
                  elsif family(sig) == DELETE
                    DELETE_SUMMARY
                  end
        return lines if lines.empty? || summary.nil?
        [{lines[0][0], summary}] + lines[1..]
      end

      # burl's own verbs that go through a list (`BurlRecipe::Stdlib`, RL8
      # unit 4b1), offered among the built-ins, each once by its clause for a
      # list. Make note is left out: its list form is `Make note ... with`
      # a table, which the built-in Make note's row already offers, as RL4's
      # set pattern was never a row of its own. Move tasks from's two forms
      # are one row, a family.
      private def self.burl_offers(library : BurlRecipe::Vocabulary, vocabulary : Vocabulary, q : String) : Array(Offer)
        ranked = library.signatures.select { |s| s.burl_own? && s.note_id != BurlRecipe::Stdlib::MAKE_NOTE }.uniq!(&.note_id)
          .compact_map { |s| rank(s, doc(s, vocabulary), q).try { |r| {r, s} } }
          .sort_by! { |r, s| {r, name_of(s)} }
        one_per_family(ranked).map { |s| Offer.new(s, doc(s, vocabulary)) }
      end

      # The reading steps (`BurlRecipe::TaskSets`), after every step that
      # changes notes, each once by its first signature: `Tasks of {x:
      # note}` for its 54, `Decompose {x: tasks}` for its four (RL8 unit
      # 5c, which 5b's step list joined), and `First of {x: tasks}` for the
      # forms with a number too.
      private def self.reader_offers(library : BurlRecipe::Vocabulary, q : String) : Array(Offer)
        library.signatures.select { |s| s.origin.built_in? && BurlRecipe::TaskSets.reader?(s.name) }.uniq!(&.label).uniq!(&.name)
          .compact_map { |s| d = reader_doc(s); rank(s, d, q).try { |r| {r, s, d} } }
          .sort_by! { |r, s, _| {r, s.label} }
          .map { |_, s, d| Offer.new(s, d) }
      end

      # A reading step's lines: what it gives, each slot's kind, and that it
      # writes nothing.
      def self.reader_doc(sig : BurlRecipe::Signature) : Array({String, String})
        lines = [{"", BurlRecipe::TaskSets.doc(sig.name) || ""}]
        sig.slots.each { |slot| lines << {slot.name, "#{slot.kind.to_s.downcase}."} }
        lines << {"Writes", "nothing"}
      end

      # This note's own verbs that fit `q`, ranked as the notebook's are.
      private def self.own_offers(body : String, row : Int32?, note_id : Int64?, q : String) : Array(Offer)
        parsed = BurlRecipe::Parser.note(body)
        inside = row.try { |r| parsed.blocks.reverse.find { |b| b.line <= r + 1 }.try(&.line) }
        BurlRecipe::Vocabulary.private_clauses(parsed, "", note_id).compact_map do |sig|
          next if sig.line == inside
          block = parsed.blocks.find(&.line.== sig.line) || next
          lines = own_doc(sig, block)
          rank(sig, lines, q).try { |r| {r, Offer.new(sig, lines, local_line: sig.line)} }
        end.sort_by! { |r, o| {r, name_of(o.signature)} }.map(&.[1])
      end

      # The name a verb is ranked and sorted by: a verb note's title, a
      # built-in's registry name, and for one of this note's own verbs its
      # words, since it has no title of its own.
      private def self.name_of(sig : BurlRecipe::Signature) : String
        sig.origin.local? ? sig.label : sig.name
      end

      # A built-in's registry spec, which says what it writes and previews;
      # nil for a verb written in a note.
      def self.spec_of(sig : BurlRecipe::Signature) : Verbs::Spec?
        return nil unless sig.origin.built_in?
        Verbs.find(sig.name).try(&.verb_spec)
      end

      # A note's own verb's doc lines, read from its block as a verb note's
      # are from its note, and where they were read.
      private def self.own_doc(sig : BurlRecipe::Signature, block : BurlRecipe::Block) : Array({String, String})
        lines = doc_lines(sig, block)
        lines << {"Doc from", "the Doc: line of this note's #{sig.label} (line #{sig.line})."}
        lines
      end

      # What a verb's block says of it: its `Doc:` line, and each slot's kind
      # and meaning.
      private def self.doc_lines(sig : BurlRecipe::Signature, block : BurlRecipe::Block?) : Array({String, String})
        text = block.try(&.lines.compact_map(&.as?(BurlRecipe::Meta)).to_h { |m| {m.key, m.value} }) || {} of String => String
        lines = [{"", text["Doc"]? || "(no Doc: line)"}]
        sig.slots.each { |slot| lines << {slot.name, "#{slot.kind.to_s.downcase}. #{text[slot.name]? || ""}".strip} }
        lines
      end

      private def self.rank(sig : BurlRecipe::Signature, doc : Array({String, String}), q : String) : Int32?
        keys = {name_of(sig).downcase, sig.pattern.downcase}
        return 0 if keys.any?(&.starts_with?(q))
        return 1 if keys.any?(&.includes?(q))
        return 2 if keys.any? { |key| in_order?(q, key) }
        words = q.split
        text = doc.map { |l, t| "#{l} #{t}" }.join(' ').downcase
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

      # The lines under the rows for `sig`: what it does, each slot's kind
      # and meaning, and for a built-in what it writes and what its preview
      # lists; for a verb note, where the doc was read.
      def self.doc(sig : BurlRecipe::Signature, vocabulary : Vocabulary) : Array({String, String})
        if spec = spec_of(sig)
          lines = [{"", spec.doc.summary}]
          spec.params.each { |param| lines << {param.name, "#{param.kind.to_s.downcase}. #{param.description}"} }
          lines << {"Writes", spec.doc.writes}
          lines << {"Preview", spec.doc.preview}
          return lines
        end
        return reader_doc(sig) if sig.origin.built_in? && BurlRecipe::TaskSets.reader?(sig.name)
        export = sig.note_id.try { |id| vocabulary.verb_notes[id]? }.try(&.parsed.export)
        lines = doc_lines(sig, export)
        lines << if sig.burl_own?
          {"Doc from", "burl's own verb text, which ships with burl and cannot be edited."}
        else
          {"Doc from", "the Doc: line of the verb note #{sig.name}."}
        end
        lines
      end

      # The words `or skip` as the step list offers them (note 2943): where
      # they begin in `typed`, and the row, when `typed` is a step that can
      # skip followed by `or`, or the start of `or skip`.
      def self.or_skip(typed : String, vocabulary : Vocabulary) : {Int32, Offer}?
        match = typed.match(/\A(.*\S)\s+(or(?: (?:s(?:ki?)?)?)?)\z/) || return nil
        return nil unless readings(match[1], vocabulary).any?(&.signature.skippable?)
        words = BurlRecipe::Signature.new("or skip", "or.skip", nil, BurlRecipe::Origin::BuiltIn)
        {typed.size - match[2].size, Offer.new(words, [{"Doc", "Skips this step when the thing it names is not in the note."}])}
      end

      # The names bound before line `row` (0-based) of `body` read as
      # `format`, with their kinds and lines: what a slot offers first.
      # A fence is read from its own first line.
      def self.bindings(body : String, format : String, row : Int32, vocabulary : Vocabulary,
                        note_id : Int64? = nil) : Hash(String, BurlRecipe::Linter::Binding)
        library = vocabulary.library
        graph = BurlRecipe::Graph.new(library)
        linter = if format == FORMAT
                   BurlRecipe::Linter.new(body.split('\n')[0...row].join('\n'), library, graph, note_id)
                 else
                   fence = Recipe.fences(body).find { |d| d.first <= row + 1 <= d.first + d.lines.size }
                   return {} of String => BurlRecipe::Linter::Binding unless fence
                   above = fence.lines[0...(row + 1 - fence.first)].join('\n')
                   BurlRecipe::Linter.new(above, library, graph, note_id, fence: true, first: fence.first)
                 end
        linter.run
        linter.bindings
      end

      # Whether line `row` of `body` is a place a step is written: a line
      # of a recipe note that is neither a header nor a meta line, as
      # burl-recipe's parser reads it, or a line inside a ```recipe fence
      # of a markdown note.
      def self.step_line?(body : String, format : String, row : Int32) : Bool
        if format == FORMAT
          return false if row.zero?
          number = row + 1
          BurlRecipe::Parser.note(body).blocks.none? do |block|
            block.line == number || block.lines.any? { |l| l.is_a?(BurlRecipe::Meta) && l.line == number }
          end
        else
          fence_step_line?(Recipe.fences(body), row)
        end
      end

      # The same for a markdown note, from its recipe fences.
      def self.fence_step_line?(fences : Array(BurlRecipe::Fence), row : Int32) : Bool
        fences.any? { |d| d.first <= row + 1 < d.first + d.lines.size }
      end

      # Whether `typed`, a step being written, already reads as a verb, so
      # the completer has nothing to offer.
      def self.reads_as_step?(typed : String, vocabulary : Vocabulary) : Bool
        step = BurlRecipe::Parser.fence([typed], 1).blocks.first?.try(&.lines.first?.as?(BurlRecipe::Step))
        return false if step.nil? || step.tokens.empty?
        !vocabulary.library.best(step.tokens).empty?
      end

      # Every reading of one written step, `step` (its words, after any
      # Given/When/Then/And), each as the step list offers it, once (RL8
      # unit 7): the step list reopened on a line puts it first, and a rest
      # on the line shows its doc. With `body`, the note's text, this note's
      # own verbs read too, with their lines. A line that reads two ways
      # gives both, as its lint mark names both.
      def self.readings(step : String, vocabulary : Vocabulary, body : String? = nil,
                        note_id : Int64? = nil) : Array(Offer)
        tokens = step_tokens(step) || return [] of Offer
        locals, parsed = own_locals(body, note_id)
        vocabulary.library.best(tokens, locals).map(&.[0]).uniq! { |s| {s.note_id, s.name, s.line, s.skeleton} }
          .uniq!(&.pattern).map { |sig| offer_of(sig, vocabulary, parsed) }
      end

      # The step a line no verb reads is nearest: the one its lint mark
      # suggests, `Did you mean "..."?`, by its first word as the linter
      # finds it (`Linter#unknown`); nil when no step starts with that word.
      def self.near(step : String, vocabulary : Vocabulary, body : String? = nil, note_id : Int64? = nil) : Offer?
        tokens = step_tokens(step) || return nil
        locals, parsed = own_locals(body, note_id)
        first = tokens[0].text.downcase
        sig = (locals + vocabulary.library.signatures).find { |s| s.elements.first?.as?(String).try(&.downcase) == first }
        sig.try { |s| offer_of(s, vocabulary, parsed) }
      end

      private def self.step_tokens(step : String) : Array(BurlRecipe::Token)?
        read = BurlRecipe::Parser.fence([step], 1).blocks.first?.try(&.lines.first?.as?(BurlRecipe::Step))
        return nil if read.nil? || read.tokens.empty?
        read.tokens
      end

      private def self.own_locals(body : String?, note_id : Int64?) : {Array(BurlRecipe::Signature), BurlRecipe::NoteModule?}
        return {[] of BurlRecipe::Signature, nil} unless body
        parsed = BurlRecipe::Parser.note(body)
        {BurlRecipe::Vocabulary.private_clauses(parsed, "", note_id), parsed}
      end

      # One step as the step list offers it, for a written line read as it
      # (RL8 unit 7): its doc lines, and for one of this note's own verbs,
      # given the note's text, its line.
      def self.offer(sig : BurlRecipe::Signature, vocabulary : Vocabulary, body : String? = nil) : Offer
        offer_of(sig, vocabulary, body.try { |b| BurlRecipe::Parser.note(b) })
      end

      private def self.offer_of(sig : BurlRecipe::Signature, vocabulary : Vocabulary, parsed : BurlRecipe::NoteModule?) : Offer
        if sig.origin.local? && (block = parsed.try(&.blocks.find(&.line.== sig.line)))
          return Offer.new(sig, own_doc(sig, block), local_line: sig.line)
        end
        return Offer.new(sig, reader_doc(sig)) if sig.origin.built_in? && BurlRecipe::TaskSets.reader?(sig.name)
        Offer.new(sig, doc(sig, vocabulary))
      end
    end
  end
end
