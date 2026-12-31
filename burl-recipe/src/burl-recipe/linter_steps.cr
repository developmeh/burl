require "levenshtein"

module BurlRecipe
  class Linter
    alias Reading = {Signature, Array({Slot, Token})}

    # One step: which verb it calls, each value against its slot, the
    # calls it makes into other verb notes, and the names it binds.
    private def step(block : Block, tokens : Array(Token), names : Array(Token), line : Int32, skip : Token?) : Nil
      readings = listed(@vocabulary.best(tokens, @locals))
      if readings.empty?
        if problem = filter_problem(tokens)
          message, first, last = problem
          return add(line, tokens[first].start, tokens[last].stop, message)
        end
        return add(line, tokens[0].start, tokens[-1].stop, find_first(tokens, names) || wrong_shape(tokens) || unknown(tokens))
      end
      reading = choose(readings)
      unless reading
        patterns = readings.map { |r| "\"#{r[0].pattern}\"" }.join(" and ")
        message = takes_none(readings) || "This step reads as #{patterns}. Say it so only one fits."
        return add(line, tokens[0].start, tokens[-1].stop, message)
      end
      sig, slots = reading
      slots = slots.map { |slot, token| {pattern_slot(sig, slot, token), token} }
      sig = giving(sig, slots)
      place_problems(slots, line)
      find_problems(sig, slots, line)
      table_text(sig, slots, line)
      empty_problems(sig, slots, line) unless skip && sig.skippable?
      taking_problems(sig, slots, line)
      skip.try { |word| no_skip(line, sig, word) } unless sig.skippable?
      @reads << StepRead.new(line, sig, words(sig, tokens), block.line, slots, names,
        !skip.nil? && sig.skippable?, tokens)
      @fields = fields(slots)
      slots.each { |slot, token| value(sig, slot, token, line) }
      @fields = [] of String
      calls(block, sig, tokens, line)
      bind(sig, names, line) unless names.empty?
    end

    NO_SKIP = %(This step takes no "or skip". It goes on a step that names a place in a note.)

    NO_SKIP_LIST = %(Delete of a list takes no "or skip": an empty list already deletes nothing.)

    # `or skip` on a step that could not skip anything, with the fix that
    # takes it off.
    private def no_skip(line : Int32, sig : Signature, skip : Token) : Nil
      written = raw(line)
      fixed = written[0...skip.start].rstrip + written[skip.stop..]
      list = sig.label == "Delete" && sig.slots.any? { |slot| slot.name == "t" }
      @problems << Problem.new(line, skip.start, skip.stop, list ? NO_SKIP_LIST : NO_SKIP, fix: Edit.new(line, [fixed]))
    end

    # What a name holds: its binding, or a field's (`task.due`), whose kind
    # is the field's. Nil for a word that is neither.
    private def bound(word : String) : Binding?
      whole = @bindings[word]?
      return whole if whole
      ref = Fields.ref(word) || return nil
      base = @bindings[ref.name]? || return nil
      kind = Fields.kind(base.kind, ref.field) || return nil
      Binding.new(kind, base.line)
    end

    # Why `word` is a field its value has not got; nil when it is one, or no
    # name in scope is before its dot.
    private def field_problem(word : String) : String?
      return nil if @bindings.has_key?(word)
      return KEEPS_NOTHING if word == NOTHING
      ref = Fields.ref(word) || return nil
      return KEEPS_NOTHING if ref.name == NOTHING
      @bindings[ref.name]?.try { |base| Fields.problem(ref, base.kind) }
    end

    # `slot`, saying whether the value it is given is words rather than a
    # pattern: a name standing alone where a query or a glob goes is, but
    # for the verb's own slot, which holds the pattern its caller wrote
    # (SPEC 2, *A value never changes what a step means*).
    private def pattern_slot(sig : Signature, slot : Slot, token : Token) : Slot
      pattern = slot.part.try { |part| part.role.words? || part.role.query? || part.role.count? } ||
                (sig.origin.built_in? && TaskSets.pattern?(sig.name, slot.name))
      return slot unless pattern && token.kind.word?
      slot.copy_with(words: !@bindings[token.text]?.try(&.slot))
    end

    # A type told apart in a way it is not: `line named`.
    private def place_problems(slots : Array({Slot, Token}), line : Int32) : Nil
      slots.each do |slot, token|
        part = slot.part || next
        type, how = part.type, part.how
        next unless part.role.words? && type && how
        Places.problem(type, how).try { |problem| add(line, token.start, token.stop, problem) }
      end
    end

    # The readings a step is linted against: a verb's clause for an empty
    # list is left out while another clause reads too. Which of a list's
    # clauses runs, the list's or the empty one's, is chosen by the list's
    # count when the run is compiled (RL8, *Preview is a compile pass*),
    # so a list that fits both reads as the list's here.
    private def listed(readings : Array(Reading)) : Array(Reading)
      full = readings.reject { |r| r[0].slots.any?(&.empty) }
      full.empty? ? readings : full
    end

    # The fields of the rows a step is given: in that step, `{field}` in a
    # quote is filled from each row (REVIEW 2153), so it names something.
    # Rows that are marked still name their fields, so the one mark says
    # what is wrong; JSON that does not parse names none that can be
    # known, so nil: that step's `{word}`s are not checked until it does.
    private def fields(slots : Array({Slot, Token})) : Array(String)?
      slots.each do |slot, token|
        # A row or rows a name holds has its columns known only once it is
        # read, so its fields are left to the run, which fills them or
        # fails naming the column (RL8 unit 5, slice example 2).
        return nil if (slot.kind.rows? || slot.kind.row?) && token.kind.word?
        # One row as a JSON object names its fields as rows do (RL8 4b1).
        next unless (slot.kind.set? || slot.kind.row?) && token.kind.json?
        return nil unless token.closed && Sets.parses?(token.text)
        return Sets.fields(token.text)
      end
      [] of String
    end

    # The columns of a step's own words, the ones its pattern spells out
    # rather than the values filling its slots: the words CALLS links and
    # the verb ink draws.
    private def words(sig : Signature, tokens : Array(Token)) : Array({Int32, Int32})
      sig.word_indices(tokens).map { |k| {tokens[k].start, tokens[k].stop} }
    end

    # The one reading a step means. Readings with the same words are
    # clauses of one verb, chosen by the kinds of the values passed
    # (ADR-0064, ruling 2): the clause whose slots every value fits, and
    # among those the one that most values fit exactly by their form. Nil
    # when that still leaves more than one.
    private def choose(readings : Array(Reading)) : Reading?
      readings = placed(table_named(readings))
      return readings[0] if readings.size == 1
      return nil unless readings.map(&.[0].skeleton).uniq!.size == 1
      fitting = readings.select { |r| r[1].all? { |slot, token| fits?(slot, token) } }
      return fitting[0] if fitting.size == 1
      return near_fit(readings) || unbound_name(readings) if fitting.empty?
      scored = fitting.map { |r| {r, r[1].count { |slot, token| slot.takes?(form_kind(token)) }} }
      best = scored.max_of(&.[1])
      top = scored.select { |s| s[1] == best }
      top.size == 1 ? top[0][0] : nil
    end

    # `Find table named "..." in` one note is the step whose table is pinned
    # to its heading; in a list of notes it is `Find` as any other type.
    private def table_named(readings : Array(Reading)) : Array(Reading)
      pinned = readings.find { |r| r[0].name == TaskSets::FIND_TABLE && r[0].origin.built_in? } || return readings
      source = pinned[1][-1][1]
      lists = source.kind.word? && bound(source.text).try(&.kind.notes?)
      lists ? readings.reject { |r| r[0].same?(pinned[0]) } : [pinned]
    end

    # `readings` less each that reads a link or a quote as the name of a
    # place, which only a name can be, while another reads the step too:
    # `Add text "x" to "Journal"` takes the note Journal. A name that holds
    # a list is a place only where no clause takes that list itself:
    # `Delete drafts` is each of drafts, whether it holds none, one or more,
    # and in `Move calls to done` the list `done` is the place.
    private def placed(readings : Array(Reading)) : Array(Reading)
      whole = readings.flat_map do |r|
        r[1].compact_map { |slot, token| token.start if slot.part.nil? && listed?(token) && slot.takes?(form_kind(token)) }
      end.to_set
      kept = readings.reject do |r|
        r[1].any? { |slot, token| slot.part.try(&.role.held?) && (!token.kind.word? || whole.includes?(token.start)) }
      end
      kept.empty? ? readings : kept
    end

    # Whether `token` is a name that holds a list.
    private def listed?(token : Token) : Bool
      token.kind.word? && !!form_kind(token).try(&.set?)
    end

    # When no clause fits because a name in the step is not bound, the first
    # clause, so the mark says that and not that the step reads two ways.
    private def unbound_name(readings : Array(Reading)) : Reading?
      readings.find { |r| r[1].any? { |_, token| token.kind.word? && bound(token.text).nil? } }
    end

    # When no clause fits, the one clause every value fits but for one
    # item given where several belong, or several where one does, so the
    # step is marked for that (`Linter.one_or_several`) rather than as two
    # readings: `Tasks of t` with `t` one task (RL8 unit 5c).
    private def near_fit(readings : Array(Reading)) : Reading?
      near = readings.select do |r|
        r[1].all? { |slot, token| fits?(slot, token) || slot.takes?(bound(token.text).try(&.kind.pair)) }
      end
      near.size == 1 ? near[0] : nil
    end

    # Whether a value can fill `slot` at all: a link fills a note slot, a
    # quote fills text, an attachment, or the kind its form reads as, a bound
    # name or a field fills its own kind, and a text block fills text.
    private def fits?(slot : Slot, token : Token) : Bool
      kind = slot.kind
      return token.kind.word? && slot.takes?(form_kind(token)) if slot.part.try(&.role.held?)
      # `.due` after `taking` is a field of each item, checked against the
      # list the clause takes (`#taking_problems`).
      return true if slot.part.try(&.role.field?)
      case token.kind
      in TokenKind::Link   then slot.note?
      in TokenKind::Quoted then kind.text? || kind.attachment? || form_kind(token) == kind
      in TokenKind::Word   then form_kind(token) == kind
      in TokenKind::Json   then kind.rows? || (kind.row? && token.text.lstrip.starts_with?('{'))
      in TokenKind::Block  then kind.text?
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
      in TokenKind::Word  then bound(token.text).try(&.kind)
      in TokenKind::Json  then token.text.lstrip.starts_with?('{') ? Kind::Row : Kind::Rows
      in TokenKind::Block then Kind::Text
      end
    end

    private def date?(text : String) : Bool
      !text.match(/\A\{(#{DATE_WORDS.join('|')})\}\z/).nil? || !text.match(/\A\d{4}-\d\d-\d\d\z/).nil?
    end

    # Why a reading step's filters do not read, when its words start one
    # (RL8 unit 6b): a filter written twice, one that is no filter, one with
    # no value, or `and` with nothing after it, with the tokens it is about.
    private def filter_problem(tokens : Array(Token)) : {String, Int32, Int32}?
      @vocabulary.signatures.each do |sig|
        next if sig.filters.empty?
        read = sig.tail(tokens) || next
        return read.problem if read.problem
      end
      nil
    end

    private def unknown(tokens : Array(Token)) : String
      hint = @vocabulary.near(tokens, @locals).try { |near| " Did you mean \"#{near.pattern}\"?" }
      "No verb reads this step.#{hint}"
    end

    # No clause takes one of the values: what the step takes there, what it
    # was given, and `Rows from` for a list where rows are taken. Nil when
    # each value has some clause that takes it, so two clauses really do fit.
    private def takes_none(readings : Array(Reading)) : String?
      return nil unless readings.map { |r| {r[0].skeleton, r[1].size} }.uniq!.size == 1
      readings[0][1].each_with_index do |(_, token), i|
        next if readings.any? { |r| fits?(*r[1][i]) }
        what = given(token) || next
        slots = readings.map { |r| r[1][i][0] }
        text = "#{readings[0][0].label} takes #{Linter.any_of(slots)} here; #{what}."
        rows = slots.any?(&.kind.rows?) && form_kind(token).try(&.set?)
        return rows ? "#{text} Rows from makes rows of a list." : text
      end
      nil
    end

    # A quote where rows, a task or another thing no quote can be belongs.
    private def list_quoted(sig : Signature, slot : Slot, token : Token) : String?
      kind = slot.kind
      return nil if slot.part || slot.literal || !token.closed
      return nil if kind.text? || kind.attachment? || kind.note? || kind.date?
      what = given(token) || return nil
      "#{sig.label} takes #{Linter.any_of([slot])} here; #{what}."
    end

    # The words are a step's, but the value in a slot with its own reading
    # rule could not be read: what that slot takes.
    private def wrong_shape(tokens : Array(Token)) : String?
      (@locals + @vocabulary.signatures).each do |sig|
        next if sig.shapes.empty? || sig.elements.size != tokens.size
        pairs = sig.elements.zip(tokens)
        next unless pairs.all? { |element, token| !element.is_a?(String) || (token.kind.word? && token.text.compare(element, case_insensitive: true) == 0) }
        pairs.each do |element, token|
          next unless element.is_a?(Slot)
          takes = case sig.shapes[element.name]?
                  when Shape::Number then "a whole number from 1"
                  when Shape::Taking then "a field such as .link, a query or count"
                  when Shape::Places then %(what to find and where)
                  end
          next unless takes
          what = given(token) || next
          example = sig.shapes[element.name].places? ? %(, as heading named "Log" in [[Plan]]) : ""
          return "#{sig.label} takes #{takes} here#{example}; #{what}."
        end
      end
      nil
    end

    # A value and what it is, as a mark says it; nil for a name that holds
    # nothing.
    private def given(token : Token) : String?
      kind = form_kind(token) || return nil
      case token.kind
      in TokenKind::Link   then "#{token.text} is a note"
      in TokenKind::Quoted then "\"#{token.text}\" is #{Linter.a(kind)}"
      in TokenKind::Word
        line = bound(token.text).try { |b| " (line #{b.line})" unless b.slot }
        "#{token.text} is #{Linter.a(kind)}#{line}"
      in TokenKind::Json  then "a JSON value is #{Linter.a(kind)}"
      in TokenKind::Block then "a text block is text"
      end
    end

    # What the clauses of a step take in one slot, the one-item kinds first:
    # "a task or tasks", and "a list" for every kind of list.
    def self.any_of(slots : Array(Slot)) : String
      kinds = slots.map(&.kind).uniq!
      return "a list" if kinds.all?(&.set?) && kinds.size == Kind.values.count(&.set?)
      words = slots.sort_by { |s| s.kind.set? ? 1 : 0 }
        .map { |s| s.part.try(&.role.held?) ? "a place in a note" : a(s.kind) }.uniq!
      words.size == 1 ? words[0] : "#{words[0...-1].join(", ")} or #{words[-1]}"
    end

    private def value(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      # What `taking` takes of each item is a field of the list's kind, which
      # the step that takes it checks.
      return if slot.part.try(&.role.field?)
      if slot.part.try(&.role.held?) && !token.kind.word?
        return add(line, token.start, token.stop, note_replaced(sig, token) || Places::NOT_A_PLACE)
      end
      case token.kind
      in TokenKind::Link then link(sig, slot, token, line)
      in TokenKind::Quoted
        if problem = list_quoted(sig, slot, token)
          return add(line, token.start, token.stop, problem)
        end
        quoted(slot, token, line)
        status(sig, slot, token, line)
        verb_query(sig, slot, token, line)
      in TokenKind::Word  then name(sig, slot, token, line)
      in TokenKind::Json  then json(sig, slot, token, line)
      in TokenKind::Block then block(sig, slot, token, line)
      end
    end

    # The text under a step: text, each `{word}` in it checked on its own
    # line of the block. A fence and a literal are written as typed, and the
    # word that ends a heading line may be a mark such as `{board}`.
    private def block(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      unless slot.kind.text?
        return add(line, token.start, token.stop, "#{sig.label}'s {#{slot.name}} is #{Linter.a(slot.kind)}; a text block is text.")
      end
      under = token.block || return
      return if slot.literal || under.fence
      # The block's lines hold its text with its indentation taken off.
      lines = under.text.split('\n')
      Braces.of_block(under.text).each do |brace|
        at = under.line + 1 + brace.line
        margin = raw(at).size - lines[brace.line].size
        problem = word_problem(brace.word, @fields) || next
        next if brace.mark && !Fields.ref(brace.word).try { |ref| @bindings.has_key?(ref.name) }
        add(at, margin + brace.start, margin + brace.stop, problem)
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
      unless slot.note?
        return add(line, token.start, token.stop,
          "#{sig.label}'s {#{slot.name}} is #{Linter.a(slot.kind)}; #{token.text} is a note.")
      end
      ref = token.ref || return
      return if @vocabulary.resolve.call(ref)
      add(line, token.start, token.stop, "No note is titled \"#{ref.target}\".")
    end

    private def quoted(slot : Slot, token : Token, line : Int32) : Nil
      return add(line, token.start, token.stop, "This quote has no closing \".") unless token.closed
      return if slot.literal
      if slot.kind.date?
        return if date?(token.text)
        return add(line, token.start, token.stop, "A date is \"{today}\", \"{yesterday}\", \"{tomorrow}\" or \"2026-11-18\".")
      end
      names(token.text, token, line, @fields)
    end

    # A query given to a verb that matches with it is read as one written
    # after `matching`.
    private def verb_query(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      return unless token.closed && handed(sig, slot.name).any? { |to| to.signature.name == TaskSets::TASKS && to.slot.name == "m" }
      TaskSets.no_day_written(token.text).try { |problem| add(line, token.start, token.stop, problem) }
    end

    # `Tasks of ... with status` takes "open" or "done", and `Notes of ...
    # with status` "archived" or "live" (RL8 unit 5c), with or without
    # (unit 6c). `with title matching` takes a regular expression that reads.
    private def status(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      return unless sig.origin.built_in? && token.closed
      if sig.name == TaskSets::NOTES && {"r", "xr"}.includes?(slot.name)
        TaskSets.regex_problem(token.text).try { |problem| add(line, token.start, token.stop, problem) }
        return
      end
      if sig.name == TaskSets::TASKS && slot.name == "m"
        TaskSets.no_day_written(token.text).try { |problem| add(line, token.start, token.stop, problem) }
      end
      return unless {"s", "xs"}.includes?(slot.name)
      case sig.name
      when TaskSets::TASKS
        add(line, token.start, token.stop, TaskSets::STATUS_WORDS) unless TaskSets::STATUSES.includes?(token.text)
      when TaskSets::NOTES
        add(line, token.start, token.stop, TaskSets::NOTE_STATUS_WORDS) unless TaskSets::NOTE_STATUSES.includes?(token.text)
      end
    end

    # Each `{word}` in `text` that is no date word, bound name or one of
    # `fields`, marked on `token`.
    private def names(text : String, token : Token, line : Int32, fields : Array(String)?) : Nil
      Braces.of(text).each do |brace|
        word_problem(brace.word, fields).try { |problem| add(line, token.start, token.stop, problem) }
      end
    end

    # Why the word in braces `word` fills nothing: a field its value has not
    # got, no name at all, or both a column of the step's row and a bound
    # name. Nil when it is a date word, a bound name, one of `fields` or a
    # field, when `fields` cannot be known, and when the braces are text.
    private def word_problem(word : String, fields : Array(String)?) : String?
      return nil unless fields
      return nil if DATE_WORDS.includes?(word)
      if fields.includes?(word)
        return @bindings[word]?.try { |name| Linter.two_meanings(word, name.line) }
      end
      return nil if bound(word) || !Braces.fill?(word, !fields.empty?)
      field_problem(word) || "{#{word}} is not a date word (today, yesterday, tomorrow) or a bound name."
    end

    private def name(sig : Signature, slot : Slot, token : Token, line : Int32) : Nil
      bound = bound(token.text)
      return add(line, token.start, token.stop, field_problem(token.text) || unbound(token.text, slot)) unless bound
      return if slot.takes?(bound.kind)
      return add(line, token.start, token.stop, Places::NOT_A_PLACE) if slot.part.try(&.role.held?)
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

    # The names after `as`, each bound with its kind. One name binds what
    # the step gives. Several split it (RL8, REVIEW 2468 item 1): on a list
    # the names before the last take one item each and the last takes the
    # rest, as a list; `Destructure` names a row's cells, which are text.
    # Whether a list is long enough, or a row wide enough, is known only
    # once it is read, so the run says (`Run#split`). `_` holds a place
    # among them and binds nothing (Paul, 2026-12-21).
    private def bind(sig : Signature, names : Array(Token), line : Int32) : Nil
      start, stop = names[0].start, names[-1].stop
      if twice = names.map(&.text).tally.find { |word, n| n > 1 && word != NOTHING }
        return add(line, start, stop, "#{twice[0]} is named twice in this as.")
      end
      return unless names.all? { |name| bindable?(sig, name, line) }
      return add(line, start, stop, "as _ keeps nothing. Leave it out.") if names.size == 1 && names[0].text == NOTHING
      kind = sig.result.not_nil!
      destructure = sig.origin.built_in? && TaskSets::DESTRUCTURES.includes?(sig.name)
      return unless parts?(sig, names, line)
      if names.size > 1 && !destructure && !kind.set?
        return add(line, start, stop, "#{sig.label} gives #{Linter.a(kind)}, so this as takes one name.")
      end
      names.each_with_index do |name, k|
        next if name.text == NOTHING
        found = sig.name == TaskSets::DESTRUCTURE_TASK ? TaskSets.part_kind(name.text) : nil
        @bindings[name.text] = Binding.new(found || name_kind(kind, destructure, k == names.size - 1, names.size), line)
      end
    end

    # Whether each name `Destructure {t: task}` gives is a task's part,
    # marking each that is not (RL8 unit 5c). Any other step's names are.
    private def parts?(sig : Signature, names : Array(Token), line : Int32) : Bool
      return true unless sig.origin.built_in? && sig.name == TaskSets::DESTRUCTURE_TASK
      unknown = names.reject { |name| TaskSets.part_kind(name.text) }
      unknown.each { |name| add(line, name.start, name.stop, TaskSets.no_part(name.text)) }
      unknown.empty?
    end

    # The kind of one of several names: a row's cell is text; on a list,
    # the last name is the rest and every other name one item. One name
    # binds what the step gives, as it always has, unless it names a cell.
    private def name_kind(kind : Kind, destructure : Bool, last : Bool, count : Int32) : Kind
      return Kind::Text if destructure
      return kind if count == 1 || last
      kind.pair || kind
    end

    # Whether `name` can be bound by `sig`'s step, marking it when not.
    private def bindable?(sig : Signature, name : Token, line : Int32) : Bool
      unless name.text.matches?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
        add(line, name.start, name.stop, "\"#{name.text}\" is not a name: letters, digits and _, not starting with a digit.")
        return false
      end
      if DATE_WORDS.includes?(name.text)
        add(line, name.start, name.stop, "#{name.text} is a date word, which every step reads as the run's day. Bind another name.")
        return false
      end
      unless sig.result
        add(line, name.start, name.stop, "\"#{sig.pattern}\" gives nothing to bind, so \"as #{name.text}\" binds nothing.")
        return false
      end
      if earlier = @bindings[name.text]?
        add(line, name.start, name.stop, "#{name.text} is already bound on line #{earlier.line}. A name is bound once.")
        return false
      end
      true
    end

    # A word that could be either of two things (SPEC 0, rule 3: a name means
    # the same thing to the end of the recipe). A run knows no line for the
    # name.
    def self.two_meanings(word : String, line : Int32? = nil) : String
      also, which = line ? {"a name bound on line #{line}", "one on line #{line}"} : {"a bound name", "bound name"}
      "{#{word}} is a column of this row and also #{also}. Rename the #{which}."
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
      in Kind::Heading     then "a heading"
      in Kind::Headings    then "headings"
      in Kind::Line        then "a line"
      in Kind::Lines       then "lines"
      in Kind::Code        then "a code block"
      in Kind::Codes       then "code blocks"
      end
    end

    # One item passed where several belong, or several where one belongs
    # (plan 430 RL5, AC 5; REVIEW 2150 item 4): "Pin takes one task, but
    # new is several (line 3)", "Move takes several tasks, but t is one". A
    # verb's own slot names no line: it is bound where the verb is written.
    def self.one_or_several(sig : Signature, kind : Kind, name : String, bound : Binding) : String
      item = (kind.set? ? kind.pair : kind) || kind
      word = item.code? ? "code block" : item.to_s.downcase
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
require "./linter_near"
