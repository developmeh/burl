require "./find"
require "./made_names"

module Burl
  module Recipe
    # What the places of a recipe's steps remember (slice 3, note 2892; SPEC
    # 2, *What Find remembers*): `heading named "Log" in [[Plan]]` and
    # `"h2[Costs] > table" in [[Plan]]`, whose names are typed in full, keep the
    # line ids of what they found in their quote (`BurlRecipe::Remembered`).
    # `.bind` writes them as the recipe is saved, and `.resync` writes the
    # words again when a heading they name is renamed. A table named in a slot
    # of its own, `table named "Filed"`, is `TableRefs`'.
    module PlaceRefs
      # One quote: its line, its columns (the marks included), the note it is
      # looked for in, its words and ids, and how a step asks for them.
      record Ref, line : Int32, start : Int32, stop : Int32, note : Int64, words : String, ids : Array(String),
        type : String?, how : String?, skip : Bool = false do
        def query? : Bool
          how.nil?
        end

        # How many headings the words name.
        def names : Int32
          query? ? BurlRecipe::Remembered.names(words).try(&.size) || 0 : 1
        end

        # The names the words give: of headings, or of the thing named.
        def called : Array(String)
          return [words] unless query?
          BurlRecipe::Remembered.names(words).try(&.compact_map(&.pattern.try(&.text))) || [] of String
        end

        def ask(words : String) : BurlRecipe::Run::Ask
          typed = BurlRecipe::Filled.typed(words)
          query? ? BurlRecipe::Run::Ask.new(note, query: typed) : BurlRecipe::Run::Ask.new(note, type, how, typed)
        end

        def quote : String
          BurlRecipe::Remembered.write(words, ids, [] of String)
        end
      end

      # `body` with the ids of what each quote finds now, or nil when none
      # changes. A quote that has ids keeps them, unless the person changed
      # it: `saved` is the text the edit began from. One that finds nothing,
      # or a name two headings have, gets none. A name the recipe makes itself
      # (`MadeNames`) gets none either, and loses the ids it has here, at a
      # save by a person and at no other time.
      def self.bind(notes : Notes, body : String, format : String = FORMAT, note_id : Int64? = nil,
                    saved : String? = nil) : String?
        vocabulary = Vocabulary.of(notes)
        host = Run::VerbsHost.new(notes, vocabulary)
        made = MadeNames.of(notes, body, format, vocabulary, note_id)
        rewrite(body, refs(body, format, vocabulary, note_id)) do |ref|
          next ref.words if MadeNames.includes?(made, ref.note, ref.called)
          next if !ref.ids.empty? && (saved.nil? || saved.includes?(%("#{ref.quote}")))
          found = host.remembers(ref.ask(ref.words))
          found ? BurlRecipe::Remembered.write(ref.words, found.things, found.headings) : ref.words
        end
      end

      # `body` with each quote that remembers something of note `changed` kept
      # in step with it, or nil when none changes. One that no words here can
      # keep is left as it is.
      def self.resync(notes : Notes, body : String, changed : Int64, vocabulary : Vocabulary,
                      format : String = FORMAT, note_id : Int64? = nil) : String?
        host = Run::VerbsHost.new(notes, vocabulary)
        rewrite(body, refs(body, format, vocabulary, note_id)) do |ref|
          followed(host, ref) if ref.note == changed && !ref.ids.empty?
        end
      end

      # What the button of such a mark says.
      USE_NOW = "use what it finds now"

      # A mark for each step that no longer finds a thing it remembers, so the
      # recipe does not run: where it went, or that it is gone. The fix, **use
      # what it finds now**, takes the ids out, and the next save remembers
      # afresh. A second heading with the name hides nothing from a step.
      def self.marks(notes : Notes, body : String, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        kept = refs(reads, vocabulary).reject(&.ids.empty?)
        return [] of Issue if kept.empty?
        host = Run::VerbsHost.new(notes, vocabulary)
        lines = body.split('\n')
        kept.compact_map do |ref|
          said = lost(host, ref) || next
          line = lines[ref.line - 1]
          fixed = line[0, ref.start + 1] + ref.words + line[(ref.stop - 1)..]
          # An `or skip` step skips what is gone; a thing that moved still
          # stops the recipe, since skipping it would hide the move.
          skipped = ref.skip && said.ends_with?(" is gone.")
          said = "#{said} This step is skipped." if skipped
          Issue.new(ref.line, ref.start, ref.stop, said, info: skipped, fix: BurlRecipe::Edit.new(ref.line, [fixed]), fix_word: USE_NOW)
        end
      end

      # Those marks, and `TableRefs`' own for a table: every step that would act on
      # something else than what it remembers.
      def self.lost_marks(notes : Notes, body : String, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        marks(notes, body, reads, vocabulary) + TableRefs.taken_over(notes, body, reads, vocabulary)
      end

      # A mark for each step that calls a verb note, at any depth, with a step
      # `.marks` would mark. A run looks by the words alone, so without this the
      # verb could write under another heading that has the old name. A verb with
      # a problem in its own text has the linter's mark already.
      def self.call_marks(notes : Notes, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        lost = {} of Int64 => Int32
        reads.compact_map do |read|
          next unless read.signature.origin.notebook?
          callee = read.signature.note_id || next
          next unless vocabulary.verb_problems(callee).zero?
          count = reached(vocabulary, callee).sum { |id| lost[id] ||= lost_in(notes, id, vocabulary) }
          next if count.zero?
          start, stop = read.words.first? || {0, 0}
          title = notes.find(callee).try(&.title) || "note #{callee}"
          Issue.new(read.line, start, stop, "#{title} has #{count == 1 ? "1 problem" : "#{count} problems"}, so this step cannot run.")
        end
      end

      private def self.lost_in(notes : Notes, id : Int64, vocabulary : Vocabulary) : Int32
        note = notes.find(id) || return 0
        return 0 unless note.body.matches?(/::[0-9a-f]{32}"/)
        lost_marks(notes, note.body, Recipe.step_reads(note.body, note.format, vocabulary, id), vocabulary).count { |mark| !mark.info }
      end

      def self.reached(vocabulary : Vocabulary, verb : Int64) : Array(Int64)
        seen = [verb]
        seen.each { |id| vocabulary.library.calls[id]?.try(&.each { |call| seen << call.callee unless seen.includes?(call.callee) }) }
        seen
      end

      private def self.lost(host : Run::VerbsHost, ref : Ref) : String?
        count = ref.names
        return nil if count.zero? || ref.ids.size < count
        things = ref.ids[0...-count]
        found = host.finds(ref.ask(ref.words))
        gone = (things.empty? ? ref.ids.last(1) : things).find { |id| !found.includes?(id) } || return nil
        named = ref.query? ? BurlRecipe::Remembered.names(ref.words).try(&.last?).try(&.pattern).try(&.text) : nil
        name = named || ref.words
        now = host.heading_of(ref.note, gone)
        if things.empty?
          return "The heading #{name} this step found is gone." unless now
          return now == name ? "The heading #{name} has moved, and this step no longer finds it." : "The heading #{name} is now #{now}, and this step no longer finds it."
        end
        type = (ref.type || BurlRecipe::Query.read(BurlRecipe::Filled.typed(ref.words)).as?(Array(BurlRecipe::Query::Part)).try(&.last.type)) == "code" ? "code block" : "table"
        return "A #{type} this step found under #{name} is gone." unless now
        "The #{type} under #{name} has moved#{" to #{now}" unless now.empty? || now == name}, and this step no longer finds it."
      end

      # The quote of `ref` as it has to read now. As written, it may find more
      # than before: the query decides what is found. Words burl writes must
      # find the same things and no more, so a heading above is added until
      # they do.
      private def self.followed(host : Run::VerbsHost, ref : Ref) : String?
        count = ref.names
        return nil if count.zero? || ref.ids.size < count
        headings = ref.ids.last(count)
        things = ref.ids[0...-count]
        now = host.remembers(ref.ask(ref.words))
        if now && same?(now, things, headings, more: true)
          return BurlRecipe::Remembered.write(ref.words, now.things, now.headings)
        end
        there = host.headings(ref.note)
        names = headings.map { |id| there[id]?.try(&.words) || return nil }
        words = ref.query? ? BurlRecipe::Remembered.renamed(ref.words, names) : names[0]
        return nil if words.nil? || !(ref.query? || TableNames.quotable?(words))
        above = ref.query? ? there[headings[0]].above : [] of String
        loop do
          now = host.remembers(ref.ask(words))
          return BurlRecipe::Remembered.write(words, now.things, now.headings) if now && same?(now, things, headings)
          over = above.shift?.try { |id| there[id]? } || return nil
          words = BurlRecipe::Remembered.under(words, over.level, over.words) || return nil
        end
      end

      # Whether `now` is what a quote remembers: its tables or code blocks,
      # or its heading where it looks for that, or for what changes each day.
      private def self.same?(now : Run::VerbsHost::Remembers, things : Array(String), headings : Array(String), more : Bool = false) : Bool
        return now.things.empty? && now.headings.last == headings.last if things.empty?
        (things - now.things).empty? && (more || now.things.size == things.size)
      end

      # Each quote of `body` whose names are typed in full, in a note a link
      # names.
      def self.refs(body : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Array(Ref)
        refs(Recipe.step_reads(body, format, vocabulary, note_id), vocabulary)
      end

      private def self.refs(reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Ref)
        reads.flat_map do |read|
          names = read.slots.compact_map(&.[0].part.try(&.slot)).uniq!
          names.compact_map do |name|
            place = BurlRecipe::Places.of(read.slots, name)
            filled = place.query || (place.words if place.how == "named") || next
            token = filled[1]
            next unless token.kind.quoted? && token.closed
            link = place.source.try(&.[1].ref) || next
            note = vocabulary.resolve.call(link) || next
            next unless place.query ? BurlRecipe::Remembered.names(token.text) : BurlRecipe::Braces.of(token.text).empty?
            Ref.new(read.line, token.start, token.stop, note, token.text, token.ids || [] of String,
              place.type, place.query ? nil : place.how, read.skip)
          end
        end
      end

      # `body` with what the block gives in place of each quote's text, the
      # last first, so the columns of those before it stay right.
      private def self.rewrite(body : String, refs : Array(Ref), & : Ref -> String?) : String?
        lines = body.split('\n')
        changed = false
        refs.sort_by! { |ref| {-ref.line, -ref.start} }.each do |ref|
          quote = yield ref
          next if quote.nil? || quote == ref.quote
          line = lines[ref.line - 1]? || next
          lines[ref.line - 1] = line[0, ref.start + 1] + quote + line[(ref.stop - 1)..]
          changed = true
        end
        changed ? lines.join('\n') : nil
      end
    end
  end
end
