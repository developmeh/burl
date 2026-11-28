require "levenshtein"

module Burl
  module Recipe
    # Lints one document against a vocabulary. `note_id` is the note the
    # document is in, which the cycle check needs when that note is itself
    # a verb.
    class Linter
      DATE_WORDS = %w[today yesterday tomorrow]

      # A name bound in the document: its kind and the line binding it.
      record Binding, kind : Verbs::Kind, line : Int32

      @issues = [] of Issue
      @bindings = {} of String => Binding

      # Every name bound by the end of the run, with its kind and line --
      # what the completer offers in a slot (complete.cr).
      getter bindings

      def initialize(@doc : Document, @vocabulary : Vocabulary, @graph : Graph, @note_id : Int64? = nil)
      end

      def run : Array(Issue)
        head if @doc.mode.note?
        @doc.body_lines.each { |i| line(i) }
        @issues.sort_by! { |issue| {issue.line, issue.start} }
      end

      private def add(line : Int32, start : Int32, stop : Int32, message : String) : Nil
        @issues << Issue.new(line, start, stop, message)
      end

      private def head : Nil
        top = @doc.lines[0]? || ""
        case @doc.head
        in Document::Head::None
          add(1, 0, top.size, "A recipe note starts with \"Recipe: <name>\" or \"Verb: <pattern>\".")
        in Document::Head::Recipe
          add(1, 0, top.size, "Name the recipe after \"Recipe:\".") if @doc.head_text.empty?
        in Document::Head::Verb
          verb_head
        end
      end

      private def verb_head : Nil
        at, text = @doc.head_at, @doc.head_text
        phrase = begin
          Phrase.new(text, "", nil, Verbs::Source::Notebook, @note_id)
        rescue ex : Verbs::BadPattern
          return add(1, at, at + text.size, "This pattern does not read: #{ex.message}.")
        end
        name_stop = at + phrase.label.size
        if text.empty? || phrase.literal_count.zero?
          return add(1, at, at + text.size, "A verb's pattern starts with a word, as in \"Tidy {folder: note}\".")
        end
        shadow(phrase, at, name_stop)
        doc_lines(phrase, at, name_stop)
        phrase.slots.each { |slot| @bindings[slot.name] = Binding.new(slot.kind, 1) }
      end

      # No verb note takes a built-in's name (Paul, 2026-10-15: "No, it's
      # a lint error"), and no two verb notes read the same.
      private def shadow(phrase : Phrase, at : Int32, stop : Int32) : Nil
        @vocabulary.phrases.each do |other|
          next unless other.skeleton == phrase.skeleton
          next if other.note_id && other.note_id == @note_id
          if spec = other.spec
            add(1, at, stop, "A verb may not take a built-in's name: #{spec.pattern} is burl's own (#{spec.name}). Rename this verb.")
          else
            add(1, at, stop, "The verb note \"#{other.name}\" reads the same (#{other.pattern}), so a step could not tell them apart.")
          end
        end
      end

      # A verb note's `Doc:` line and one `<slot>: meaning` line per slot
      # (Paul, review 1483 item 2: "required and linted").
      private def doc_lines(phrase : Phrase, at : Int32, stop : Int32) : Nil
        unless @doc.doc_lines.has_key?("Doc")
          add(1, at, stop, "A verb note needs a \"Doc:\" line under its Verb: line, saying what it does.")
        end
        phrase.slots.each do |slot|
          next if @doc.doc_lines.has_key?(slot.name)
          add(1, at, stop, "{#{slot.name}} needs a line under the Doc: line saying what it means: \"#{slot.name}: ...\".")
        end
      end

      private def line(i : Int32) : Nil
        number = @doc.number(i)
        text = @doc.text(i)
        # Read before the keyword is dropped: `When every day at 07:30` is
        # an old schedule, and `every day at 07:30` alone reads as no step.
        written = Recipe.tokens(text)
        return old_schedule(written, text, number) if Schedule.old_line?(written)
        tokens, name = Vocabulary.split_binding(text)
        return if tokens.empty?
        return schedule(tokens, number) if Schedule.line?(tokens)
        step(tokens, name, number)
      end

      private def schedule(tokens : Array(Token), number : Int32) : Nil
        return not_a_recipe(tokens, number) unless @doc.head.recipe?
        if Schedule.skip_line?(tokens)
          return if Schedule.schedule_line?(@doc)
          return add(number, tokens[0].start, tokens[-1].stop, "Skip if missed needs a Schedule: line: there is no schedule to miss.")
        end
        @issues.concat(Schedule.check(tokens, number))
      end

      # A schedule written `When every ...`, as it was before `Schedule:`:
      # the mark gives the line to write in its place.
      private def old_schedule(tokens : Array(Token), text : String, number : Int32) : Nil
        return not_a_recipe(tokens, number) unless @doc.head.recipe?
        rule = text.strip.lchop("When").strip
        add(number, tokens[0].start, tokens[-1].stop, "Write this schedule as \"#{Schedule::WORD} #{rule}\".")
      end

      private def not_a_recipe(tokens : Array(Token), number : Int32) : Nil
        where = @doc.head.verb? ? "A verb runs when it is called" : "A fence runs when it is run"
        add(number, tokens[0].start, tokens[-1].stop, "#{where}; a schedule belongs in a recipe note.")
      end

      private def step(tokens : Array(Token), name : Token?, number : Int32) : Nil
        matches = @vocabulary.best(tokens)
        if matches.empty?
          return add(number, tokens[0].start, tokens[-1].stop, unknown(tokens))
        end
        if matches.size > 1
          names = matches.map { |m| "\"#{m[0].pattern}\"" }.join(" and ")
          return add(number, tokens[0].start, tokens[-1].stop, "This step reads as #{names}. Say it so only one fits.")
        end
        phrase, slots = matches[0]
        slots.each { |slot, token| value(phrase, slot, token, number) }
        calls(phrase, tokens, number)
        bind(phrase, name, number) if name
      end

      private def unknown(tokens : Array(Token)) : String
        first = tokens[0].text.downcase
        near = @vocabulary.phrases.find { |p| p.elements.first?.as?(String).try(&.downcase) == first }
        hint = near ? " Did you mean \"#{near.pattern}\"?" : ""
        "No verb reads this step.#{hint}"
      end

      private def value(phrase : Phrase, slot : Verbs::Slot, token : Token, number : Int32) : Nil
        case token.kind
        in TokenKind::Link   then link(phrase, slot, token, number)
        in TokenKind::Quoted then quoted(slot, token, number)
        in TokenKind::Word   then name(phrase, slot, token, number)
        end
      end

      private def link(phrase : Phrase, slot : Verbs::Slot, token : Token, number : Int32) : Nil
        unless slot.kind.note?
          return add(number, token.start, token.stop,
            "#{phrase.label}'s {#{slot.name}} is #{Recipe.a(slot.kind)}; #{token.text} is a note.")
        end
        ref = token.ref || return
        return if @vocabulary.resolve.call(ref)
        add(number, token.start, token.stop, "No note is titled \"#{ref.target}\".")
      end

      private def quoted(slot : Verbs::Slot, token : Token, number : Int32) : Nil
        return add(number, token.start, token.stop, "This quote has no closing \".") unless token.closed
        if slot.kind.date?
          return if token.text.match(/\A\{(#{DATE_WORDS.join('|')})\}\z/) || token.text.match(/\A\d{4}-\d\d-\d\d\z/)
          return add(number, token.start, token.stop, "A date is \"{today}\", \"{yesterday}\", \"{tomorrow}\" or \"2026-11-18\".")
        end
        token.text.scan(/\{([^{}]*)\}/) do |m|
          word = m[1]
          next if DATE_WORDS.includes?(word) || @bindings.has_key?(word)
          add(number, token.start, token.stop, "{#{word}} is not a date word (today, yesterday, tomorrow) or a bound name.")
        end
      end

      private def name(phrase : Phrase, slot : Verbs::Slot, token : Token, number : Int32) : Nil
        bound = @bindings[token.text]?
        unless bound
          return add(number, token.start, token.stop, unbound(token.text, slot))
        end
        return if bound.kind == slot.kind
        add(number, token.start, token.stop,
          "#{phrase.label}'s {#{slot.name}} is #{Recipe.a(slot.kind)}; #{token.text} is #{Recipe.a(bound.kind)} (line #{bound.line}).")
      end

      private def unbound(word : String, slot : Verbs::Slot) : String
        near = @bindings.keys.min_by? { |k| Levenshtein.distance(k, word) }
        text = "#{word} is not bound."
        if near && Levenshtein.distance(near, word) <= 2
          text += " #{near} is bound on line #{@bindings[near].line}."
        elsif slot.kind.text?
          text += " Text is written in quotes."
        end
        text
      end

      private def bind(phrase : Phrase, name : Token, number : Int32) : Nil
        unless name.text.matches?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
          return add(number, name.start, name.stop, "\"#{name.text}\" is not a name: letters, digits and _, not starting with a digit.")
        end
        if DATE_WORDS.includes?(name.text)
          return add(number, name.start, name.stop, "#{name.text} is a date word, which every step reads as the run's day. Bind another name.")
        end
        unless kind = phrase.result
          return add(number, name.start, name.stop, "\"#{phrase.pattern}\" gives nothing to bind, so \"as #{name.text}\" binds nothing.")
        end
        if earlier = @bindings[name.text]?
          return add(number, name.start, name.stop, "#{name.text} is already bound on line #{earlier.line}. A name is bound once.")
        end
        @bindings[name.text] = Binding.new(kind, number)
      end
    end
  end
end
