module Burl
  module Recipe
    # What a recipe's steps say of the notes they name, where the notebook
    # can be read (note 2883, *Where two rulings disagree*, 4 and 5).
    module NoteMarks
      def self.marks(notes : Notes, body : String, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        paths(notes, reads, body) + first_tables(notes, reads, vocabulary) + places(notes, reads, vocabulary)
      end

      # A step that writes to a place that is now two things, or none (SPEC 2,
      # *Places*). The run stops there by itself, so this is a gray note, and a
      # recipe that `Only if` skips on such a day still skips. A step above that
      # writes may make the place or take it away, so below one nothing is said.
      private def self.places(notes : Notes, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        host = nil.as(Run::VerbsHost?)
        reads.flat_map do |read|
          next [] of Issue if reader?(read) || reads.any? { |above| above.block == read.block && above.line < read.line && !reader?(above) }
          read.slots.compact_map(&.[0].part.try(&.slot)).uniq!.compact_map do |name|
            place = BurlRecipe::Places.of(read.slots, name)
            token = (place.query || place.words).try(&.[1]) || next
            next unless token.kind.quoted? && token.closed && token.ids.nil? && BurlRecipe::Braces.of(token.text).empty?
            next if token.text.empty? && marked_empty?(read)
            note = place.source.try(&.[1].ref).try { |ref| vocabulary.resolve.call(ref) } || next
            typed = BurlRecipe::Filled.typed(token.text)
            ask = place.query ? BurlRecipe::Run::Ask.new(note, query: typed) : BurlRecipe::Run::Ask.new(note, place.type, place.how, typed)
            count = found(host ||= Run::VerbsHost.new(notes, vocabulary), ask) || next
            next if count == 1
            asked = [place.query ? nil : place.type, place.query ? nil : place.how, token.text.inspect, "in", notes.find(note).try(&.title)].compact.join(' ')
            none = read.skip ? "so this step is skipped." : "and with none this step stops."
            said = count.zero? ? "There is no #{asked} now, #{none}" : "There are #{count} of #{asked}. Say which one, or this step stops."
            Issue.new(read.line, token.start, token.stop, said, info: true)
          end
        end
      end

      # A move given no words is marked already, unless the step may be skipped.
      private def self.marked_empty?(read : BurlRecipe::StepRead) : Bool
        read.signature.name.starts_with?("tasks.move_") && !read.skip
      end

      private def self.reader?(read : BurlRecipe::StepRead) : Bool
        read.signature.origin.built_in? && BurlRecipe::TaskSets.reader?(read.signature.name)
      end

      # How many things `ask` finds, or nil when the note cannot be asked.
      private def self.found(host : Run::VerbsHost, ask : BurlRecipe::Run::Ask) : Int32?
        host.find(ask).size
      rescue BurlRecipe::Refused
        nil
      end

      # A note path in quotes whose part before the first word in braces
      # names no note: `"Diary > {today}"` with no note Diary. A run would
      # stop there. A step above may make the note (`may_place?`), and so may
      # the recipe that calls a verb, so those paths are left to the run.
      private def self.paths(notes : Notes, reads : Array(BurlRecipe::StepRead), body : String) : Array(Issue)
        # Split only for a path that names no note: a long note takes long.
        lines = nil.as(Array(String)?)
        reads.flat_map do |read|
          read.slots.compact_map do |slot, token|
            next if slot.literal || !slot.note?
            next unless token.kind.quoted? && token.closed
            missing, parent = missing_part(notes, token.text) || next
            lines ||= body.split('\n')
            next if lines[read.block - 1]?.try(&.matches?(NOT_A_RECIPE))
            next if reads.any? { |above| above.block == read.block && above.line < read.line && may_place?(above, missing) }
            said = parent ? %(#{parent} has no note titled "#{missing}" under it.) : %(No note is titled "#{missing}".)
            Issue.new(read.line, token.start, token.stop, said)
          end
        end
      end

      # The first written part of `path` that names no note, and the title of
      # the note it was looked for under; nil when each is there. It is
      # split and matched as `Run#resolve_path` does.
      private def self.missing_part(notes : Notes, path : String) : {String, String?}?
        parent = nil.as(Note?)
        # An empty quote names no note either.
        return {"", nil} if path.strip.empty?
        path.split(" > ").each do |part|
          title = part.strip
          return nil if title.empty? || !BurlRecipe::Braces.of(title).empty?
          found = notes.children(parent.try(&.id)).find { |note| note.title.compare(title, case_insensitive: true) == 0 }
          return {title, parent.try(&.title)} unless found
          parent = found
        end
        nil
      end

      # The head of a block that runs only when something else calls it.
      NOT_A_RECIPE = /\A\s*(?:Verb|Background|Example):/

      # The steps that give a note the title they write, and those that move
      # one, whose title lint does not follow.
      TITLES = /\Anote\.(?:retitle|from_template|make_)/
      MOVES  = {"note.move"}
      OWN    = {BurlRecipe::Stdlib::MAKE_NOTE, BurlRecipe::Stdlib::MOVE_UNDER}

      # Whether the step may leave a note titled `title` where the path looks
      # for one: a person's verb, a move, or a step that writes that title or
      # one with a word in braces only the run can fill.
      private def self.may_place?(read : BurlRecipe::StepRead, title : String) : Bool
        sig = read.signature
        return true if MOVES.includes?(sig.name) || sig.note_id.try { |id| OWN.includes?(id) }
        return !sig.burl_own? unless sig.origin.built_in?
        return false unless sig.name.matches?(TITLES)
        read.slots.any? do |slot, token|
          next false unless slot.kind.text?
          next true unless token.kind.quoted?
          words = slot.literal ? [] of String : BurlRecipe::Braces.of(token.text).map(&.word)
          next true unless words.all? { |word| BurlRecipe::Linter::DATE_WORDS.includes?(word) }
          token.text.strip.compare(title, case_insensitive: true) == 0
        end
      end

      # burl's own `Add rows to` a note, whose first table takes them.
      ADD_ROWS = {BurlRecipe::Stdlib::ADD_ROWS, BurlRecipe::Stdlib::ADD_ROWS_ROWS, BurlRecipe::Stdlib::ADD_ROWS_NOTES}

      # `Rows of [[Log]]` and `Add a row to [[Log]]` go by place: a table
      # added above the first changes what they read and write. A gray note
      # says so once the note has more than one, and the recipe runs.
      private def self.first_tables(notes : Notes, reads : Array(BurlRecipe::StepRead), vocabulary : Vocabulary) : Array(Issue)
        said = {} of Int64 => {Int32, String?}
        reads.compact_map do |read|
          next unless takes_first?(read.signature)
          token = read.slots.find { |slot, _| slot.name == "n" }.try(&.[1]) || next
          id = token.ref.try { |ref| vocabulary.resolve.call(ref) } || next
          note = notes.find(id) || next
          next unless note.format == "markdown"
          count, name = said[id] ||= tables(note.body)
          next if count < 2
          find = read.signature.name == BurlRecipe::TaskSets::ROWS ? "Find table named" : "table named"
          how = if name
                  %(write #{find} "#{name}" in [[#{note.title}]].)
                else
                  "give it a heading of its own and write table named with the heading's words."
                end
          Issue.new(read.line, token.start, token.stop,
            "#{note.title} has #{count} tables, and this step takes the first. To keep to that one, #{how}", info: true)
        end
      end

      private def self.takes_first?(sig : BurlRecipe::Signature) : Bool
        return true if sig.note_id.try { |id| ADD_ROWS.includes?(id) }
        return false unless sig.origin.built_in?
        sig.name == BurlRecipe::TaskSets::ROWS || (sig.name.starts_with?("rows.add") && sig.slots.none?(&.name.== "tb"))
      end

      # How many tables `body` has, and the name that finds the first: the
      # heading over it, when no other table has one with the same words and
      # a quote can hold them.
      private def self.tables(body : String) : {Int32, String?}
        tables = BurlMd.tables(body)
        return {tables.size, nil} if tables.size < 2
        named = BurlMd.named_tables(body)
        heading = named.reverse.find { |one| one.table.try(&.line) == tables[0].line }
        name = heading.try(&.name)
        name = nil unless name && TableNames.quotable?(name) && TableNames.called(named, name).size == 1
        {tables.size, name}
      end
    end
  end
end
