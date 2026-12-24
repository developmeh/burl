module BurlRecipe
  # The `Trigger:` line of a recipe: the note whose notes set it off (plan
  # 430, slice TRIGGER).
  #
  #     Trigger: the notes under [[Recipes Testing]] change
  module Trigger
    # The word a trigger line starts with.
    WORD = "Trigger:"

    FORM = "A trigger says which notes: \"#{WORD} the notes under [[Note]] change\"."

    # The link of a line that reads, `tokens` with the word `Trigger:`
    # first; nil when the line says anything else.
    def self.link(tokens : Array(Token)) : Token?
      return unless tokens.size == 6 && tokens[4].ref
      words = tokens.map(&.text.downcase)
      return unless words[1..3] == %w[the notes under] && words[5] == "change"
      tokens[4]
    end

    # The note the recipe watches, or nil: the link of the first
    # `Trigger:` line of its first block.
    def self.ref_of(note : NoteModule) : BurlMd::WikiLinks::Ref?
      block = note.blocks.first? || return nil
      return nil unless block.kind.recipe?
      meta = block.lines.compact_map(&.as?(Meta)).find { |m| m.key == "Trigger" } || return nil
      link(Lexer.tokens("#{WORD} #{meta.value}")).try(&.ref)
    end
  end
end
