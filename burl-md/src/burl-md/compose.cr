module BurlMd
  # Writing a question block: the text an agent's ask appends (plan 308,
  # slice 4). The layout is the coordinator's, ruled 2026-10-05: an `##`
  # heading carrying the marker, a blank line, then one `- [ ] ` item per
  # option, and `- [ ] Other: ___` when *other* is asked for. With no
  # options at all the block is short answer only, so its one field is a
  # bare `- [ ] ___` (plan 308: "with only blank items under it").
  module Compose
    def self.block(title : String, kind : Kind, options : Array(String), other : Bool) : String
      title = one_line(title.strip, "the title")
      raise Error.new("a question needs a title") if title.empty?
      options = options.map_with_index do |option, i|
        text = one_line(option.strip, "option #{i}")
        raise Error.new("option #{i} is empty") if text.empty?
        if Reader::FIELD.matches?(text)
          raise Error.new("option #{i} ends in ___, which makes it a field: ask for other instead")
        end
        # R2 reads it as a filled field, not a choice (burl-ff's N3).
        if text.starts_with?(Reader::OTHER)
          raise Error.new("option #{i} starts with #{Reader::OTHER}which reads as a filled field: " \
                          "ask for other instead")
        end
        text
      end
      raise Error.new("a question needs at least one option, or other") if options.empty? && !other
      # R1 reads a question of one item as a short answer, so one option
      # alone would read back as a question nobody asked (burl-ff's
      # break 5, ruled 2026-10-05). `other` makes it two items.
      if options.size == 1 && !other
        raise Error.new("a choice needs at least two options: one alone reads as a short answer, " \
                        "so add another or ask for other")
      end

      items = options.dup
      items << (options.empty? ? "___" : "Other: ___") if other
      marker = kind.single? ? "{single}" : "{multi}"
      block = String.build do |io|
        io << "## " << title << ' ' << marker << "\n\n"
        items.each_with_index do |item, i|
          io << '\n' if i > 0
          io << "- [ ] " << item
        end
      end
      read_back!(block, title, kind, items)
      block
    end

    # The block has to read back as exactly what was asked for, and the
    # parser that will read the answer is what is asked, rather than an
    # escaping rule here (which would be a second markdown grammar).
    #
    # **No input is known to fail this.** An option is paragraph text
    # after its `[ ]`, so `# x`, `- x`, `> x`, `[a]: url` and `**b**` all
    # read back as written (measured 2026-10-05), and a title is read as
    # written too. So this is the composer's own invariant, not a
    # refusal an agent should expect: a change to the layout above, or
    # to the reader, that makes the two disagree fails here before
    # anything is written. Its spec is a mutation of the layout.
    private def self.read_back!(block : String, title : String, kind : Kind, items : Array(String)) : Nil
      questions = Reader.questions(block)
      q = questions.first?
      ok = questions.size == 1 && q && q.title == title && q.kind == kind &&
           q.items.map(&.text) == items && q.state.unanswered?
      return if ok
      read = q ? "#{q.title.inspect} #{q.kind} #{q.items.map(&.text).inspect}" : "no question"
      raise Error.new("the question does not read back as written (it reads as #{read}): " \
                      "reword the title or an option")
    end

    private def self.one_line(text : String, what : String) : String
      raise Error.new("#{what} is more than one line") if text.includes?('\n') || text.includes?('\r')
      text
    end
  end
end
