require "digest/sha256"

module Burl
  # The digest of a question's note and words, as the phone's pages and the engine's
  # questions carry it: the note's stable id, the title, the kind, the lines between the
  # heading and the first option, and each option in its order, a field by its label,
  # with the lines that stand under it. Ticks and what a field holds are answers, not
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
      lines = body.split('\n')
      lead = said(lines, question.line + 1, list_start(question) - 1)
      parts = ["burl-question-words-v2", note, question.title, question.kind.to_s, lead.size.to_s]
      parts.concat(lead)
      question.items.each_with_index do |item, at|
        label = item.label || item.filled_label
        parts << (label ? "field" : "choice") << (label || item.text)
        # A question's only item reads as a field; unticked, its text is words.
        parts << item.text if item.filled_label == "" && !item.checked?
        under = said(lines, item.line + 1, question.items[at + 1]?.try(&.line.-(1)) || item.last_line)
        next if under.empty?
        parts << "under" << under.size.to_s
        parts.concat(under)
      end
      framed = String.build { |io| parts.each { |part| io << part.bytesize << ':' << part } }
      Digest::SHA256.hexdigest(framed)[0, 32]
    end

    private def self.said(lines : Array(String), first : Int32, last : Int32) : Array(String)
      (first..last).map { |i| lines[i].rstrip }.reject(&.empty?)
    end
  end
end
