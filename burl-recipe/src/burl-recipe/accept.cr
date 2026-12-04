module BurlRecipe
  # What accepting a recipe covers (ADR-0064, ruling 11; plan 430, RL3b).
  # The recipe and its own verbs are what runs, and the public verb notes
  # their steps reach; an `Example:` or `Background:` block only
  # illustrates, so editing one keeps the recipe accepted. The backend
  # hashes this text and stores the acceptance.
  module Accept
    # `body` with each `Example:` and `Background:` block left out: the
    # block's header to the line before the next block's. A block that
    # runs to the end takes the blank lines above it too, so adding an
    # example after a recipe leaves the text as it was. A note with no such
    # block is returned exactly as written, so every acceptance made
    # before examples existed keeps its hash.
    def self.text(body : String) : String
      note = Parser.note(body)
      lines = body.split('\n')
      drop = Set(Int32).new
      note.blocks.each_with_index do |block, i|
        next unless block.kind.example? || block.kind.background?
        last = (note.blocks[i + 1]?.try(&.line) || lines.size + 1) - 1
        first = block.line
        if last == lines.size
          # Up over blank lines and examples already left out, so a run of
          # examples at the end goes as one.
          while first > 1 && (lines[first - 2].blank? || drop.includes?(first - 1))
            first -= 1
          end
        end
        (first..last).each { |n| drop << n }
      end
      return body if drop.empty?
      lines.each_with_index.reject { |_, i| drop.includes?(i + 1) }.map(&.[0]).join('\n')
    end

    # The verb notes the note's own steps call, in line order: the
    # recipe's steps and its private verbs', as the linter reads them, so a
    # private verb that shadows a public one is no call to it. An example's
    # steps call nothing here.
    def self.calls(body : String, vocabulary : Vocabulary, note_id : Int64? = nil) : Array(Call)
      Calls.step_reads(body, vocabulary, note_id).compact_map do |read|
        sig = read.signature
        next unless sig.origin.notebook?
        callee = sig.note_id || next
        Call.new(read.line, callee)
      end
    end
  end
end
