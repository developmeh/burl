module BurlRecipe
  class Vocabulary
    # The step that a line no verb reads is nearest, `locals` first: of
    # those that start with its first word, the one that shares the most
    # words with it, in order, and the first of those that share as many.
    # Nil when no step starts with that word.
    def near(tokens : Array(Token), locals = [] of Signature) : Signature?
      words = tokens.compact_map { |token| token.text.downcase if token.kind.word? }
      first = tokens[0].text.downcase
      (locals + signatures).select { |sig| sig.elements.first?.as?(String).try(&.downcase) == first }
        .max_by? { |sig| Vocabulary.shared(sig, words) }
    end

    # How many of `sig`'s own words `words` holds, in order.
    def self.shared(sig : Signature, words : Array(String)) : Int32
      at = 0
      sig.elements.count do |element|
        word = element.as?(String) || next false
        found = words.index(word.downcase, at) || next false
        at = found + 1
        true
      end
    end
  end
end
