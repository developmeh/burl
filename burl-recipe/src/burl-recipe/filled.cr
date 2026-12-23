module BurlRecipe
  # A pattern with its words in braces filled in: its pieces in order, each
  # with whether it is a value. A value is only ever text (SPEC 2, *A value
  # never changes what a step means*; burl-coordinator, 2026-12-21, from
  # the security read of slice WIRE), so a `*`, a `|` or a `+project` in
  # one is matched as itself, and only what was typed is a pattern.
  struct Filled
    getter parts : Array({String, Bool})

    def initialize(@parts : Array({String, Bool}))
    end

    # `text` with nothing filled in: all of it is the pattern.
    def self.typed(text : String) : Filled
      new([{text, false}])
    end

    # The whole text, as a preview shows it.
    def text : String
      parts.join { |(piece, _)| piece }
    end

    # As a glob over a whole text, ignoring case: `?` is one character and
    # `*` any run (REVIEW 2488 Q5).
    def glob : Regex
      source = parts.join do |(piece, value)|
        next Regex.escape(piece) if value
        piece.chars.join { |c| c == '?' ? "." : c == '*' ? ".*" : Regex.escape(c.to_s) }
      end
      Regex.new("\\A(?:#{source})\\z", Regex::Options::IGNORE_CASE)
    end

    # As a regular expression over a whole text, ignoring case. Raises
    # `ArgumentError` for one that does not read.
    def regex : Regex
      source = parts.join { |(piece, value)| value ? Regex.escape(piece) : piece }
      Regex.new("\\A(?:#{source})\\z", Regex::Options::IGNORE_CASE)
    end

    # What a typed word of a task query starts with when it is a filter:
    # +project, @context, (A) or key:, each with a leading - or not.
    SIGN = /\A-?(?:\+|@|\(|[A-Za-z_]+:)/

    # As a task query: what was typed, and the words a value says, which
    # are looked for as words. A value after a typed sign, `+{p}` or
    # `due:{task.due}`, is that filter's, and is one word.
    def query : {String, Array(String)}
      typed = [] of String
      words = [] of String
      tokens.each do |token|
        if token.none?(&.[1])
          typed << token.join(&.[0])
        elsif sign = token.first[1] ? nil : token.first[0].match(SIGN).try(&.[0])
          token.each do |(piece, value)|
            next unless value && (piece.empty? || piece.each_char.any?(&.whitespace?))
            raise Refused.new("#{sign} takes one word here, and #{piece.inspect} is not one.")
          end
          typed << token.join(&.[0])
        else
          words.concat(token.join(&.[0]).split)
        end
      end
      {typed.join(' '), words}
    end

    # The pieces between the spaces that were typed.
    private def tokens : Array(Array({String, Bool}))
      all = [[] of {String, Bool}]
      parts.each do |(piece, value)|
        if value
          all.last << {piece, true}
          next
        end
        piece.split(/\s+/).each_with_index do |word, k|
          all << [] of {String, Bool} if k > 0
          all.last << {word, false} unless word.empty?
        end
      end
      all.reject(&.empty?)
    end
  end
end
