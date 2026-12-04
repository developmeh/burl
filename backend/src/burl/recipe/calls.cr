module Burl
  module Recipe
    # One step that reads as exactly one verb or clause: its note line,
    # the signature, and the columns of the verb's own words, which the
    # verb ink draws and CALLS links (plan 430, VERBLINKS review item 1,
    # VL-A). burl-recipe's linter decides them, so CALLS and the marks
    # always read a step the same way (ADR-0064, ruling 12).
    alias StepRead = BurlRecipe::StepRead

    # What a body calls, for the context pane's CALLS: each verb note
    # once, then each built-in once, both in first-use order (frame VL-02).
    alias CallList = BurlRecipe::CallList

    # Every step of `body` that reads as exactly one verb or clause. A
    # line no verb reads, an ambiguous one and a schedule line are left
    # out: the linter marks the first two, and a schedule calls nothing.
    # So CALLS lists only calls that resolve (review item 3).
    def self.step_reads(body : String, format : String, vocabulary : Vocabulary,
                        note_id : Int64? = nil) : Array(StepRead)
      library = vocabulary.library
      case format
      when FORMAT
        BurlRecipe::Calls.step_reads(body, library, note_id)
      when "markdown"
        fences(body).flat_map do |doc|
          BurlRecipe::Calls.step_reads(doc.lines.join('\n'), library, note_id, fence: true, first: doc.first)
        end
      else
        [] of StepRead
      end
    end

    def self.word_runs(line : String, words : Array({Int32, Int32})) : Array({Int32, Int32})
      BurlRecipe::Calls.word_runs(line, words)
    end

    def self.call_list(reads : Array(StepRead)) : CallList
      BurlRecipe::Calls.call_list(reads)
    end

    # Every live recipe note other than `id` with a step that calls verb
    # note `id`, by title, each with whether it is itself a verb note:
    # USED BY (frame VL-03).
    def self.callers(notes : Notes, vocabulary : Vocabulary, id : Int64) : Array({Note, Bool})
      found = notes.all.select do |note|
        note.format == FORMAT && !note.read_only? && note.id != id &&
          step_reads(note.body, FORMAT, vocabulary, note.id).any? { |read| read.signature.note_id == id }
      end
      found.sort_by! { |note| {note.title.downcase, note.id} }
      found.map { |note| {note, verb_body?(note.body)} }
    end
  end
end
