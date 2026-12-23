require "../markdown_headings"

module Burl
  module Recipe
    # The headings and tables a recipe makes itself (slice 3, note 2892;
    # burl-coordinator, 2026-12-23): by a step of its own, or of a verb it
    # calls. Such a step says what the thing is called, so there is nothing
    # to follow, and no quote that names it in that note gets an id. A recipe
    # that deletes a section and makes it again would lose the id on each run.
    module MadeNames
      # A name a step makes, and the note it makes it in: nil when the step
      # does not link the note, so it may be any.
      record Made, note : Int64?, name : String

      def self.of(notes : Notes, body : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Array(Made)
        reads = Recipe.step_reads(body, format, vocabulary, note_id)
        verbs = reads.compact_map { |read| read.signature.note_id if read.signature.origin.notebook? }
        verbs.flat_map { |verb| PlaceRefs.reached(vocabulary, verb) }.uniq!.each do |id|
          notes.find(id).try { |verb| reads += Recipe.step_reads(verb.body, verb.format, vocabulary, id) }
        end
        reads.flat_map { |read| made(read, vocabulary) }.uniq!
      end

      # Whether one of `names` is made in note `note`, in any mix of capitals.
      def self.includes?(made : Array(Made), note : Int64, names : Array(String)) : Bool
        made.any? do |one|
          (one.note.nil? || one.note == note) && names.any? { |name| name.compare(one.name, case_insensitive: true) == 0 }
        end
      end

      private def self.made(read : BurlRecipe::StepRead, vocabulary : Vocabulary) : Array(Made)
        name = read.signature.name
        adds = name == Verbs::TableAdd::NAME
        return [] of Made unless adds || Verbs::TextAdd.family?(name) || Verbs::TextReplace.family?(name)
        token = slot(read, adds ? "name" : "t") || return [] of Made
        return [] of Made unless token.kind.quoted? || token.kind.block?
        text = token.block.try(&.written) || token.text
        place = BurlRecipe::Places.of(read.slots, "p")
        link = (slot(read, "n") || place.source.try(&.[1])).try(&.ref)
        # A link that finds no note names none that a step could look in.
        note = link ? (vocabulary.resolve.call(link) || return [] of Made) : nil
        names = if adds
                  [text.split.join(' ')]
                elsif name.starts_with?("#{Verbs::TextReplace::FAMILY}_text") && heading?(place)
                  [text.strip]
                else
                  MarkdownHeadings.scan(text).map(&.text)
                end
        names.reject(&.empty?).map { |made| Made.new(note, made) }
      end

      private def self.slot(read : BurlRecipe::StepRead, name : String) : BurlRecipe::Token?
        read.slots.find { |slot, _| slot.name == name }.try(&.[1])
      end

      # Whether the place is a heading, so the words put inside it are its name.
      private def self.heading?(place : BurlRecipe::Places::Written) : Bool
        type = place.type || place.query.try do |query|
          BurlRecipe::Query.read(BurlRecipe::Filled.typed(query[1].text)).as?(Array(BurlRecipe::Query::Part)).try(&.last.type)
        end
        type ? BurlRecipe::Places::HEADINGS.includes?(type) : false
      end
    end
  end
end
