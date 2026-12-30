module BurlRecipe
  class Linter
    # `sig`, giving what this step finds: Find's result is what it asks for,
    # so each step has its own (SPEC 2, *What Find gives*).
    private def giving(sig : Signature, slots : Array({Slot, Token})) : Signature
      return sig unless sig.origin.built_in? && sig.name == Find::FIND
      sig.giving(Find.gives(asked_kind(Places.of(slots, Find::SLOT))))
    end

    # Why a step starting `Find first` does not read; nil for any other.
    private def find_first(tokens : Array(Token), names : Array(Token)) : String?
      return nil unless tokens.size > 1 && tokens.first(2).all?(&.kind.word?)
      return nil unless tokens.first(2).map(&.text.downcase) == %w[find first]
      Find.first_problem(names.first?.try(&.text))
    end

    # The kind of one thing a place asks for. A query is read as its note's
    # format reads it. A note the step does not link has a format only the
    # run knows, so there a query that reads as markdown's is one, and any
    # other is a task search; the run stops when it gives something else.
    private def asked_kind(written : Places::Written) : Kind
      written.type.try { |type| return Places.kind(type) }
      query = written.query.try { |_, token| query_text(token) } || return Kind::Line
      case format = written.source.try { |_, token| format_of(token) }
      when "markdown", nil
        parts = Query.read(query)
        return Query.kind(parts) unless parts.is_a?(String)
        format ? Kind::Line : Kind::Task
      when "todotxt" then Kind::Task
      else                Kind::Line
      end
    end

    # What a place asks of a note whose format has none of it, and a query
    # that does not read, each marked where it is written.
    private def find_problems(sig : Signature, slots : Array({Slot, Token}), line : Int32) : Nil
      sig.shapes.each do |name, shape|
        next unless shape.place? || shape.places?
        written = Places.of(slots, name)
        source = written.source.try(&.[1]) || next
        # `task matching "..."` is words, not a quoted query.
        if written.how == "matching" && (words = written.words.try(&.[1])) && words.closed
          TaskSets.no_day_written(words.text).try { |problem| add(line, words.start, words.stop, problem) }
        end
        format = format_of(source)
        if query = written.query.try(&.[1])
          query_problem(query, source, format).try { |problem| add(line, query.start, query.stop, problem) }
        elsif (type = written.type) && format && (missing = Places.missing(type, format))
          add(line, source.start, source.stop, "#{note_words(source)} is #{Linter.format_words(format)}, so it has no #{missing}.")
        end
      end
    end

    private def query_problem(query : Token, source : Token, format : String?) : String?
      return nil unless query.closed
      if format == "todotxt" && (problem = TaskSets.no_day_written(query.text))
        return problem
      end
      parts = Query.read(query_text(query))
      case format
      when "markdown" then parts.as?(String)
      when nil        then nil
      else
        return nil if parts.is_a?(String) || parts.none?(&.pattern)
        takes = format == "todotxt" ? "what matching takes, as +home due:today" : "the line to look for, with * and ?"
        "#{note_words(source)} is #{Linter.format_words(format)}, and this query is for a markdown note. Write #{takes}."
      end
    end

    # A query as written, each word in braces standing for the value it will
    # be filled with.
    private def query_text(token : Token) : Filled
      parts = [] of {String, Bool}
      at = 0
      Braces.of(token.text).each do |brace|
        parts << {token.text[at...brace.start], false} << {token.text[brace.start...brace.stop], true}
        at = brace.stop
      end
      parts << {token.text[at..], false}
      Filled.new(parts.reject { |(piece, _)| piece.empty? })
    end

    # The format of the note a link names, or nil when only the run knows.
    private def format_of(token : Token) : String?
      ref = token.ref || return nil
      @vocabulary.resolve.call(ref).try { |id| @vocabulary.formats[id]? }
    end

    private def note_words(token : Token) : String
      token.ref.try(&.target) || token.text
    end

    def self.format_words(format : String) : String
      case format
      when "todotxt"  then "a todo.txt note"
      when "richtext" then "a rich text note"
      else                 "a #{format} note"
      end
    end
  end
end
