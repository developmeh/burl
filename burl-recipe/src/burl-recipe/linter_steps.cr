require "levenshtein"

module BurlRecipe
  class Linter
    alias Reading = {Signature, Array({Slot, Token})}

    # One step: which verb it calls, each value against its slot, the
    # calls it makes into other verb notes, and the name it binds.
    private def step(block : Block, tokens : Array(Token), name : Token?, line : Int32) : Nil
      readings = @vocabulary.best(tokens, @locals)
      if readings.empty?
        return add(line, tokens[0].start, tokens[-1].stop, unknown(tokens))
      end
      reading = choose(readings)
      unless reading
        names = readings.map { |r| "\"#{r[0].pattern}\"" }.join(" and ")
        return add(line, tokens[0].start, tokens[-1].stop, "This step reads as #{names}. Say it so only one fits.")
      end
      sig, slots = reading
      @reads << StepRead.new(line, sig, words(sig, tokens), block.line, slots, name)
      @fields = fields(slots)
      slots.each { |slot, token| value(sig, slot, token, line) }
      @fields = [] of String
      calls(block, sig, tokens, line)
      archive_note(sig, tokens, line)
      bind(sig, name, line) if name
    end

    # The gray note on a step that archives, or that calls a verb note
    # which does (plan 430 backlog (h); REVIEW 2194, Paul's answer A). It is
    # information: preview, step through, run and a schedule are as before
    # ("preview is a tool not a gate", Paul, 2026-12-05).
    private def archive_note(sig : Signature, tokens : Array(Token), line : Int32) : Nil
      text = if sig.name == ARCHIVE && sig.origin.built_in?
               ARCHIVE_NOTE
             elsif (callee = sig.note_id) && !sig.origin.local? && @vocabulary.archives?(callee)
               "#{title(callee)} archives a note, which cannot be fully undone: its version history is not kept."
             end
      return unless text
      @problems << Problem.new(line, tokens[0].start, tokens[-1].stop, text, info: true)
    end

    # The fields of the rows a step is given: in that step, `{field}` in a
    # quote is filled from each row (REVIEW 2153), so it names something.
    # Rows that are marked still name their fields, so the one mark says
    # what is wrong; JSON that does not parse names none that can be
    # known, so nil: that step's `{word}`s are not checked until it does.
    private def fields(slots : Array({Slot, Token})) : Array(String)?
      slots.each do |slot, token|
        next unless slot.kind.set? && token.kind.json?
        return nil unless token.closed && Sets.parses?(token.text)
        return Sets.fields(token.text)
      end
      [] of String
    end

    # The columns of a step's own words, the ones its pattern spells out
    # rather than the values filling its slots: the words CALLS links and
    # the verb ink draws.
    private def words(sig : Signature, tokens : Array(Token)) : Array({Int32, Int32})
      sig.elements.each_with_index.compact_map do |element, k|
        {tokens[k].start, tokens[k].stop} if element.is_a?(String)
      end.to_a
    end

    # The one reading a step means. Readings with the same words are
    # clauses of one verb, chosen by the kinds of the values passed
    # (ADR-0064, ruling 2): the clause whose slots every value fits, and
    # among those the one that most values fit exactly by their form. Nil
    # when that still leaves more than one.
    private def choose(readings : Array(Reading)) : Reading?
      return readings[0] if readings.size == 1
      return nil unless readings.map(&.[0].skeleton).uniq!.size == 1
      fitting = readings.select { |r| r[1].all? { |slot, token| fits?(slot.kind, token) } }
      return fitting[0] if fitting.size == 1
      return nil if fitting.empty?
      scored = fitting.map { |r| {r, r[1].count { |slot, token| form_kind(token) == slot.kind }} }
      best = scored.max_of(&.[1])
      top = scored.select { |s| s[1] == best }
      top.size == 1 ? top[0][0] : nil
    end

    # Whether a value can fill a slot of `kind` at all: a link fills a note
    # slot, a quote fills text, an attachment, or the kind its form reads
    # as, and a bound name fills its own kind.
    private def fits?(kind : Kind, token : Token) : Bool
      case token.kind
      in TokenKind::Link   then kind.note?
      in TokenKind::Quoted then kind.text? || kind.attachment? || form_kind(token) == kind
      in TokenKind::Word   then @bindings[token.text]?.try(&.kind) == kind
      in TokenKind::Json   then kind.rows? || (kind.row? && token.text.lstrip.starts_with?('{'))
      end
    end

    # The kind a value's own form says it is: a link is a note, a quoted
    # date word or date is a date, a quoted path is a note, other quotes
    # are text, and a name has the kind it was bound with.
    private def form_kind(token : Token) : Kind?
      case token.kind
      in TokenKind::Link then Kind::Note
      in TokenKind::Quoted
        if date?(token.text)
          Kind::Date
        elsif token.text.includes?(" > ")
          Kind::Note
        else
          Kind::Text
        end
      in TokenKind::Word then @bindings[token.text]?.try(&.kind)
      in TokenKind::Json then token.text.lstrip.starts_with?('{') ? Kind::Row : Kind::Rows
      end
    end

    private def date?(text : String) : Bool
      !text.match(/\A\{(#{DATE_WORDS.join('|')})\}\z/).nil? || !text.match(/\A\d{4}-\d\d-\d\d\z/).nil?
    end

    private def unknown(tokens : Array(Token)) : String
      first = tokens[0].text.downcase
      near = (@locals + @vocabulary.signatures).find { |s| s.elements.first?.as?(String).try(&.downcase) == first }
      hint = near ? " Did you mean \"#{near.pattern}\"?" : ""
      "No verb reads this step.#{hint}"
    end

    private def value(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      case token.kind
      in TokenKind::Link   then link(sig, slot, token, line)
      in TokenKind::Quoted then quoted(slot, token, line)
      in TokenKind::Word   then name(sig, slot, token, line)
      in TokenKind::Json   then json(sig, slot, token, line)
      end
    end

    # Rows given to a row or rows slot: JSON that reads as rows, and each
    # cell's `{word}` a date word or a bound name, as in a quote (ADR-0064,
    # ruling 10). JSON that does not parse is marked by the parser.
    private def json(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      unless slot.kind.rows? || slot.kind.row?
        return add(line, token.start, token.stop, "#{sig.label}'s {#{slot.name}} is #{Linter.a(slot.kind)}; a JSON value is rows.")
      end
      return unless token.closed
      rows = Sets.from_json(token.text)
      return add(line, token.start, token.stop, rows) if rows.is_a?(String)
      if slot.kind.row? && rows.count > 1
        return add(line, token.start, token.stop, "#{sig.label}'s {#{slot.name}} is a row; this is #{rows.noun}.")
      end
      rows.items.each do |row|
        row.cells.each_value { |cell| names(cell, token, line, [] of String) }
      end
    end

    private def link(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      unless slot.kind.note?
        return add(line, token.start, token.stop,
          "#{sig.label}'s {#{slot.name}} is #{Linter.a(slot.kind)}; #{token.text} is a note.")
      end
      ref = token.ref || return
      return if @vocabulary.resolve.call(ref)
      add(line, token.start, token.stop, "No note is titled \"#{ref.target}\".")
    end

    private def quoted(slot : Slot, token : Token, line : Int32) : Nil
      return add(line, token.start, token.stop, "This quote has no closing \".") unless token.closed
      if slot.kind.date?
        return if date?(token.text)
        return add(line, token.start, token.stop, "A date is \"{today}\", \"{yesterday}\", \"{tomorrow}\" or \"2026-11-18\".")
      end
      names(token.text, token, line, @fields)
    end

    # Each `{word}` in `text` that is no date word, bound name or one of
    # `fields`, marked on `token`.
    private def names(text : String, token : Token, line : Int32, fields : Array(String)?) : Nil
      return unless fields
      text.scan(/\{([^{}]*)\}/) do |m|
        word = m[1]
        next if DATE_WORDS.includes?(word) || @bindings.has_key?(word) || fields.includes?(word)
        add(line, token.start, token.stop, "{#{word}} is not a date word (today, yesterday, tomorrow) or a bound name.")
      end
    end

    private def name(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      bound = @bindings[token.text]?
      return add(line, token.start, token.stop, unbound(token.text, slot)) unless bound
      return if bound.kind == slot.kind
      if bound.kind.pair == slot.kind
        return add(line, token.start, token.stop, Linter.one_or_several(sig, slot.kind, token.text, bound))
      end
      add(line, token.start, token.stop,
        "#{sig.label}'s {#{slot.name}} is #{Linter.a(slot.kind)}; #{token.text} is #{Linter.a(bound.kind)} (line #{bound.line}).")
    end

    private def unbound(word : String, slot : Slot) : String
      near = @bindings.keys.min_by? { |k| Levenshtein.distance(k, word) }
      text = "#{word} is not bound."
      if near && Levenshtein.distance(near, word) <= 2
        text += " #{near} is bound on line #{@bindings[near].line}."
      elsif slot.kind.text?
        text += " Text is written in quotes."
      end
      text
    end

    private def bind(sig : Signature, name : Token, line : Int32) : Nil
      unless name.text.matches?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
        return add(line, name.start, name.stop, "\"#{name.text}\" is not a name: letters, digits and _, not starting with a digit.")
      end
      if DATE_WORDS.includes?(name.text)
        return add(line, name.start, name.stop, "#{name.text} is a date word, which every step reads as the run's day. Bind another name.")
      end
      unless kind = sig.result
        return add(line, name.start, name.stop, "\"#{sig.pattern}\" gives nothing to bind, so \"as #{name.text}\" binds nothing.")
      end
      if earlier = @bindings[name.text]?
        return add(line, name.start, name.stop, "#{name.text} is already bound on line #{earlier.line}. A name is bound once.")
      end
      @bindings[name.text] = Binding.new(kind, line)
    end

    # "a note", "an attachment", "a date", "text", "a task", "tasks".
    def self.a(kind : Kind) : String
      case kind
      in Kind::Note        then "a note"
      in Kind::Attachment  then "an attachment"
      in Kind::Date        then "a date"
      in Kind::Text        then "text"
      in Kind::Row         then "a row"
      in Kind::Rows        then "rows"
      in Kind::Task        then "a task"
      in Kind::Tasks       then "tasks"
      in Kind::Notes       then "notes"
      in Kind::Attachments then "attachments"
      end
    end

    # One item passed where several belong, or several where one belongs
    # (plan 430 RL5, AC 5; REVIEW 2150 item 4): "Pin takes one task, but
    # new is several (line 3)", "Move takes several tasks, but t is one". A
    # verb's own slot names no line: it is bound where the verb is written.
    def self.one_or_several(sig : Signature, kind : Kind, name : String, bound : Binding) : String
      item = (kind.set? ? kind.pair : kind) || kind
      word = item.to_s.downcase
      where = bound.slot ? "" : " (line #{bound.line})"
      if kind.set?
        "#{sig.label} takes several #{word}s, but #{name} is one#{where}"
      else
        "#{sig.label} takes one #{word}, but #{name} is several#{where}"
      end
    end
  end
end

require "./linter_calls"
