module BurlRecipe
  class Run
    # A thing in a note, found for a step that writes to it: its lines'
    # stable ids, and the ids of the lines inside it, which `text of` means
    # (SPEC 2, *Places*). `line` is the one that names it, a heading's own.
    record Spot, note : Int64, kind : Kind, line : String, lines : Array(String), inside : Array(String) do
      # The place as a verb is given it.
      def to_json_any : JSON::Any
        JSON.parse({"note" => note, "kind" => kind.to_s.downcase, "line" => line, "lines" => lines, "inside" => inside}.to_json)
      end

      # The place a verb was given, back from `#to_json_any`. Nil when the
      # value is not one.
      def self.from_json_any(value : JSON::Any) : Spot?
        fields = value.as_h? || return nil
        note = fields["note"]?.try(&.as_i64?) || return nil
        kind = fields["kind"]?.try(&.as_s?).try { |word| Kind.parse?(word) } || return nil
        line = fields["line"]?.try(&.as_s?) || return nil
        lines, inside = {"lines", "inside"}.map { |key| fields[key]?.try(&.as_a?).try(&.compact_map(&.as_s?)) || [] of String }
        new(note, kind, line, lines, inside)
      end
    end

    # What a step asks a note for: a type and how it is told apart, or a
    # query. The host reads them, since the note's format says how. `days`
    # is the run's date words, for `due:today` in a task query.
    record Ask, note : Int64, type : String? = nil, how : String? = nil, words : Filled? = nil, query : Filled? = nil,
      days : Hash(String, String) = {} of String => String

    # What `ref` reads, or nil when no name in scope is `ref`'s, or it holds
    # text, which has no fields. Raises `Refused` for a field the value has
    # not got.
    def field(ref : Fields::Ref) : Value?
      base = @bindings[ref.name]? || return nil
      return nil if base.is_a?(String)
      found = Fields.read(base, ref.field, @host)
      return found unless found.nil?
      if base.is_a?(Row)
        raise Refused.new("#{ref.name} has no column #{ref.field}; its cells have no names") unless base.named
        raise Refused.new("#{ref.name} has no column #{ref.field}; its columns are #{base.cells.keys.join(", ")}")
      end
      raise Refused.new("#{ref.name} has no #{ref.field}")
    end

    # The value a word names, a bound name's or a field's; nil when it
    # names none.
    private def named(word : String) : Value?
      @bindings[word]? || Fields.ref(word).try { |ref| field(ref) }
    end

    # A value written into text: a note's title, a row's first cell, a
    # list's items joined.
    private def written(value : Value) : String?
      case value
      in Int64       then @host.title(value)
      in String      then value
      in Attached    then value.filename
      in Task        then value.text
      in Row         then value.key
      in HeadingItem then value.words
      in LineItem    then value.text
      in CodeItem    then value.text
      in Tasks, Rows, Notes, Attachments, Headings, Lines, Codes
        value.item_labels.join(", ")
      end
    end

    # "{today}" and the other date words, any bound name and any field,
    # written into a quoted value. What is written in is not read again.
    def expand(text : String) : String
      text.gsub(Braces::WORD) { |whole| fill($~[1]) || whole }
    end

    private def fill(word : String) : String?
      named(word).try { |value| written(value) }
    end

    # The text a block gives: a fence and a literal as typed, any other
    # with its words filled in.
    private def block_text(slot : Slot, token : Token) : String
      return token.text if slot.literal || token.block.try(&.fence)
      Braces.fill_block(token.text) { |word| fill(word) }
    end

    # The pattern `token` gives `slot`, which knows what was typed from what
    # a value says. A name alone is words, unless it is the verb's own slot,
    # which holds the pattern its caller wrote (`Slot#words`), with what a
    # value filled in there still only text.
    private def filled(slot : Slot, token : Token) : Filled
      given = token.kind.word? && !slot.words ? @patterns[token.text]? : nil
      return given if given
      if token.kind.quoted? && !slot.literal
        parts = [] of {String, Bool}
        at = 0
        Braces.of(token.text).each do |brace|
          value = fill(brace.word) || next
          parts << {token.text[at...brace.start], false} << {value, true}
          at = brace.stop
        end
        parts << {token.text[at..], false}
        return Filled.new(parts.reject { |(piece, value)| piece.empty? && !value })
      end
      Filled.new([{written(slot_value(slot, token)) || "", slot.words}])
    end

    # The tasks a query keeps: the host reads what was typed, in task
    # search's language, and a value's words are looked for in the text.
    private def matching(tasks : Tasks, query : Filled) : Tasks
      typed, words = query.query
      tasks = @host.matching(tasks, TaskSets.dated(typed, date_words), @today.to_s("%Y-%m-%d")) if words.empty? || !typed.empty?
      Tasks.new(tasks.items.select { |task| TaskSets.says?(task, words) })
    end

    # Everything the place in `step`'s slot `name` finds, by the host.
    private def spots(step : Step, name : String) : Array(Spot)
      written = Places.of(step.slots, name)
      if held = written.held
        value = slot_value(*held)
        # A list is a place while it holds one thing (Paul, 2026-12-21,
        # REVIEW 2890).
        return [@host.spot(value)] of Spot unless value.is_a?(SetValue)
        unless value.count == 1
          said = "#{held[1].text} has #{value.noun}, and a place is one thing"
          raise value.count == 0 ? NotThere.new(said, "#{held[1].text} holds no #{value.item_word}") : Refused.new(said)
        end
        return [@host.spot(Run.only(value))] of Spot
      end
      source = written.source || raise PathMissing.new("this step names no note")
      note = slot_value(*source).as?(Int64) || raise PathMissing.new("a note is needed here")
      @host.find(Ask.new(note, written.type, written.how,
        written.words.try { |words| filled(*words) }, written.query.try { |query| filled(*query) }, date_words))
    end

    # The one item of a list that has one.
    def self.only(value : Value) : Value
      case value
      when Tasks    then value.items[0]
      when Headings then value.items[0]
      when Lines    then value.items[0]
      when Codes    then value.items[0]
      else               raise Refused.new(Places::NOT_A_PLACE)
      end
    end

    # The one thing the place in `step`'s slot `name` is. Two, or none, stop
    # the step (REVIEW 2880 Q1): burl never guesses which was meant.
    private def spot(step : Step, name : String) : Spot
      found = spots(step, name)
      return found[0] if found.size == 1
      asked = place_words(step, name)
      raise NotThere.new("there is no #{asked}", not_found(step, name)) if found.empty?
      raise Refused.new("there are #{found.size} of #{asked}; say which one")
    end

    # What a place that found nothing says: "Plan has no heading named Status".
    private def not_found(step : Step, name : String) : String?
      written = Places.of(step.slots, name)
      note = written.source.try { |source| slot_value(*source).as?(Int64) } || return nil
      what = if query = written.query
               filled(*query).text.inspect
             else
               type = written.type == "code" ? "code block" : written.type
               [type, written.how, written.words.try { |words| filled(*words).text }].compact.join(' ')
             end
      "#{@host.title(note) || "note #{note}"} has no #{what}"
    end

    # A place as a reason names it: `heading named "Log" in Plan`.
    private def place_words(step : Step, name : String) : String
      written = Places.of(step.slots, name)
      what = [written.type, written.how].compact
      written.words.try { |words| what << filled(*words).text.inspect }
      written.query.try { |query| what << filled(*query).text.inspect }
      note = written.source.try { |source| slot_value(*source).as?(Int64) }
      what << "in" << (@host.title(note) || "note #{note}") if note
      what.join(' ')
    end
  end
end
