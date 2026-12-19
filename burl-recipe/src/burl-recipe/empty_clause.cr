module BurlRecipe
  # A verb whose clause for a list goes on with the rest of it needs a
  # clause for an empty list, so the calls on the rest have somewhere to
  # end (Paul, REVIEW 2468 item 2: "A but its an autofix"; SLICE RL8, *What
  # this slice adds*, item 2). This is read from the note's own text: the
  # clauses of one verb live in the note that writes it (ADR-0064, ruling
  # 3), so the mark and its fix need no notebook, as the shape marks need
  # none (`Fix`).
  module EmptyClause
    # One mark per list clause that goes on with the rest of its list and
    # has no clause for the empty list beside it in the note, on its
    # header line, with the fix that writes that clause.
    def self.problems(blocks : Array(Block), text : Array(String), first : Int32) : Array(Problem)
      verbs = blocks.compact_map { |block| clause(block) }
      out = [] of Problem
      verbs.each do |block, sig|
        k = rest_slot(block, sig) || next
        next if verbs.any? { |_, other| empty_of?(other, sig, k) }
        raw = text[block.line - first]
        message = "#{sig.label} goes on with the rest of a list, but has no clause for an empty one."
        out << Problem.new(block.line, block.head_at, raw.size, message, fix: fix(block, sig, k, text, first))
      end
      out
    end

    # A `Verb:` block and its pattern, or nil for another block or a
    # pattern that does not read (the linter marks that).
    private def self.clause(block : Block) : {Block, Signature}?
      return nil unless block.kind.verb?
      {block, Signature.new(block.head, "", nil, Origin::Local, line: block.line)}
    rescue BadPattern
      nil
    end

    # Which of the clause's list slots it goes on with: a step of the
    # clause that reads as this verb and is given, in that slot, the last
    # name of a split (`Decompose items as task and others`). Nil when it
    # calls itself with no rest, which is not this mark's to say.
    private def self.rest_slot(block : Block, sig : Signature) : Int32?
      steps = block.lines.compact_map(&.as?(Step))
      rests = rests(block)
      return nil if rests.empty?
      steps.each do |step|
        filled = sig.read(step.tokens) || next
        filled.each_with_index do |(slot, token), k|
          next if !slot.kind.set? || slot.empty || !token.kind.word?
          return k if rests.includes?(token.text)
        end
      end
      nil
    end

    # The names a clause binds to the rest of a list: the last name of each
    # split written in it (`as task and others`).
    def self.rests(block : Block) : Array(String)
      block.lines.compact_map { |line| (step = line.as?(Step)) && step.names.size > 1 ? step.names[-1].text : nil }
    end

    # Whether `other` is `sig`'s clause for an empty list in slot `k`: the
    # same words, and slot `k` the same list kind written `no <kind>`.
    private def self.empty_of?(other : Signature, sig : Signature, k : Int32) : Bool
      return false unless other.skeleton == sig.skeleton
      slot = other.slots[k]? || return false
      slot.empty && slot.kind == sig.slots[k].kind
    end

    # The clause the fix writes, after the list clause's last line: a
    # blank line, the header with slot `k` written `no <kind>`, `Doc:
    # Nothing is left.`, and the list clause's slot lines as they are
    # written, with no steps.
    private def self.fix(block : Block, sig : Signature, k : Int32, text : Array(String), first : Int32) : Edit
      header = text[block.line - first]
      metas = block.lines.compact_map(&.as?(Meta))
      doc = metas.find(&.key.== "Doc")
      pad = " " * (doc ? doc.at : header.size - header.lstrip.size + 2)
      slot_lines = metas.select { |m| sig.slots.any?(&.name.== m.key) }.map { |m| text[m.line - first] }
      lines = ["", header[0, block.head_at] + empty_head(block.head, k), "#{pad}Doc: Nothing is left."] + slot_lines
      Edit.new(last_line(block, text, first), lines, insert: true)
    end

    # `head` with its `k`th slot's kind written `no <kind>`.
    private def self.empty_head(head : String, k : Int32) : String
      seen = -1
      head.gsub(Pattern::SLOT) do |whole, match|
        seen += 1
        next whole unless seen == k
        name, _, kind = match[1].partition(':')
        "{#{name.strip}: no #{kind.strip}}"
      end
    end

    # The block's last line that is not blank: its own lines, a table or
    # text under a step included, up to the next header.
    private def self.last_line(block : Block, text : Array(String), first : Int32) : Int32
      last = block.line
      ((block.line - first + 1)...text.size).each do |i|
        stripped = text[i].strip
        break if Parser.header_of(stripped)
        last = first + i unless stripped.empty?
      end
      last
    end
  end
end

module BurlRecipe
  module EmptyClause
    # The clause for a list written at `line` in `blocks`, with its clause
    # for an empty list: the empty clause's line, the list slot's name, and
    # the names the list clause gives the rest. Nil for a clause that takes
    # no list, or has no empty clause beside it.
    def self.list_clause(blocks : Array(Block), line : Int32) : {Int32, String, Array(String)}?
      verbs = blocks.compact_map { |block| clause(block) }
      found = verbs.find { |b, _| b.line == line } || return nil
      block, sig = found
      k = sig.slots.index { |s| s.kind.set? && !s.empty } || return nil
      empty = verbs.find { |_, other| empty_of?(other, sig, k) } || return nil
      {empty[0].line, sig.slots[k].name, rests(block)}
    end
  end
end
