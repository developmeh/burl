module BurlMd
  # The line edits an answer makes. Every edit rewrites one item's line
  # and nothing else; a checkbox is written `[x]` or `[ ]`, whatever case
  # the body had.
  #
  # **No todo.txt stamping.** burl's box toggle rewrites a ticked line
  # with creation and completion dates; an answer line must stay
  # `- [x] Option A` (plan 308, "question items are never adopted"), so
  # an answer is written here and never through that path.
  module Answer
    # Choosing item *index*: under `{single}` it is ticked and every
    # other ticked item unticked, in the same edits (plan 308: "single
    # choice is enforced at write time"); under `{multi}` it is toggled.
    def self.choose(body : String, question : Question, index : Int32) : Array(Edit)
      item = item(body, question, index)
      raise Error.new("item #{index} is a short-answer field: answer it with text") if item.field?
      if question.kind.multi?
        return [tick(item, !item.checked?)]
      end
      edits = [] of Edit
      edits << tick(item, true) unless item.checked?
      question.items.each_with_index do |other, i|
        edits << tick(other, false) if i != index && other.checked?
      end
      edits.sort_by!(&.line)
    end

    # Filling field *index* with *text*: `- [ ] Other: ___` becomes
    # `- [x] Other: <text>`. Under `{single}` the other ticked items are
    # unticked, as for a choice. A filled field is filled again the same
    # way, its old answer replaced (plan 308, P1).
    def self.fill(body : String, question : Question, index : Int32, text : String) : Array(Edit)
      item = item(body, question, index)
      raise Error.new("item #{index} is not a short-answer field") unless label = item.label || item.filled_label
      answer = text.strip
      raise Error.new("an answer cannot be empty") if answer.empty?
      raise Error.new("an answer is one line") if answer.includes?('\n') || answer.includes?('\r')
      # Written as-is, `see ___` re-reads as an open field labelled
      # `see `, and a ticked open field is Invalid: the answer would
      # break its own question. Refused rather than rewritten, because
      # the words are the person's (burl-ff's break 4, ruled 2026-10-05).
      if Reader::FIELD.matches?(answer)
        raise Error.new("an answer cannot end in ___, which reads as an empty field")
      end
      cell = Reader::CHECKBOX.match(item.raw) || raise Stale.new("line #{item.line} has no checkbox")
      sentinel = cell[0]
      sentinel = sentinel[0, cell[1].size] + 'x' + sentinel[cell[1].size + 1..]
      after = sentinel + label + answer
      after += "\r" if item.raw.ends_with?('\r')
      edits = [Edit.new(item.line, item.raw, after)]
      if question.kind.single?
        question.items.each_with_index do |other, i|
          edits << tick(other, false) if i != index && other.checked?
        end
      end
      edits.sort_by!(&.line)
    end

    # The item, after checking the question still reads as it did: every
    # one of its lines unchanged, so no edit is computed against a body
    # the question was not read from.
    private def self.item(body : String, question : Question, index : Int32) : Item
      item = question.items[index]? || raise Error.new("no item #{index}: the question has #{question.items.size}")
      lines = body.split('\n')
      question.items.each do |i|
        raise Stale.new("line #{i.line} has changed since the question was read") unless lines[i.line]? == i.raw
      end
      item
    end

    private def self.tick(item : Item, checked : Bool) : Edit
      cell = Reader::CHECKBOX.match(item.raw) || raise Stale.new("line #{item.line} has no checkbox")
      at = cell[1].size
      Edit.new(item.line, item.raw, item.raw[0, at] + (checked ? 'x' : ' ') + item.raw[at + 1..])
    end
  end
end
