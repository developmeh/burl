require "digest/sha256"

module Burl
  # The digest of a question's note and words, as the phone's pages and the engine's
  # questions carry it: the note's stable id, the title, the kind, and each option in its order,
  # a field by its label. Ticks and what a field holds are answers, not
  # words. Each part is framed by its length.
  module QuestionWords
    def self.digest(note : String, question : BurlMd::Question) : String
      parts = ["burl-question-words-v1", note, question.title, question.kind.to_s]
      question.items.each do |item|
        label = item.label || item.filled_label
        parts << (label ? "field" : "choice") << (label || item.text)
      end
      framed = String.build { |io| parts.each { |part| io << part.bytesize << ':' << part } }
      Digest::SHA256.hexdigest(framed)[0, 32]
    end
  end
end
