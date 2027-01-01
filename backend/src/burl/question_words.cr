require "digest/sha256"

module Burl
  # The digest of a question's note and words, as the phone's pages and the engine's
  # questions carry it: the note's stable id, the title, the kind, every line from the heading
  # to the last option's end that is not an option's first line, and each option in its order,
  # a field by its label. Ticks and what a field holds are answers, not
  # words. Blank lines and spaces at a line's end are left out. Each part is
  # framed by its length.
  module QuestionWords
    # The line a question's option list starts on, as the card is cut
    # (`HtmlExport.card_span`): what stands between the heading and it is
    # shown as part of the question.
    def self.list_start(question : BurlMd::Question) : Int32
      question.items.first?.try(&.line) || question.line + 1
    end

    def self.digest(note : String, body : String, question : BurlMd::Question) : String
      firsts = question.items.map(&.line).to_set
      upto = question.items.last?.try(&.last_line) || question.line
      lines = body.split('\n')
      said = (question.line + 1..upto).reject { |i| firsts.includes?(i) }
      said = said.map { |i| lines[i].rstrip }.reject(&.empty?)
      parts = ["burl-question-words-v2", note, question.title, question.kind.to_s, said.size.to_s]
      parts.concat(said)
      question.items.each do |item|
        label = item.label || item.filled_label
        parts << (label ? "field" : "choice") << (label || item.text)
        # A question's only item reads as a field; unticked, its text is words.
        parts << item.text if item.filled_label == "" && !item.checked?
      end
      framed = String.build { |io| parts.each { |part| io << part.bytesize << ':' << part } }
      Digest::SHA256.hexdigest(framed)[0, 32]
    end
  end
end
