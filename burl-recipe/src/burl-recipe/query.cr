module BurlRecipe
  # A markdown query, `"h2[Costs] > table"` (SPEC 2, *Finding things in a
  # note*): types, each with a pattern in brackets or none, a space between
  # two meaning anywhere under and ` > ` directly under. The linter reads it
  # to mark one that does not read, and the notebook to find what it names.
  module Query
    TYPES = Places::HEADINGS + %w[table code line task]

    # One part: its type, its pattern, and whether it is directly under the
    # part before it.
    record Part, type : String, pattern : Filled? = nil, direct : Bool = false

    # The parts of `query`, or why it does not read. Only what was typed is
    # read as a type, a bracket or a `>`: a value is text wherever it is.
    def self.read(query : Filled) : Array(Part) | String
      chars = query.parts.flat_map { |(piece, value)| piece.chars.map { |c| {c, value} } }
      parts = [] of Part
      direct = false
      at = 0
      while at < chars.size
        c, value = chars[at]
        if !value && c.whitespace?
          at += 1
        elsif !value && c == '>'
          return "A > stands between two things, as h1 > h2." if parts.empty? || direct
          direct = true
          at += 1
        else
          read = part(chars, at, direct)
          return read if read.is_a?(String)
          part, at = read
          if above = parts.last?
            return "Nothing is under a #{above.type}; only a heading holds other things." unless Places::HEADINGS.includes?(above.type)
          end
          parts << part
          direct = false
        end
      end
      return "This query is empty. Write what to find, as h2[Costs]." if parts.empty?
      return "A > stands between two things, as h1 > h2." if direct
      parts
    end

    # The kind of what a query finds: its last part's.
    def self.kind(parts : Array(Part)) : Kind
      Places.kind(parts.last.type)
    end

    # The part at `at` and where it ends, or why it does not read.
    private def self.part(chars : Array({Char, Bool}), at : Int32, direct : Bool) : {Part, Int32} | String
      stop = at
      while stop < chars.size && !chars[stop][1] && (chars[stop][0].ascii_alphanumeric? || chars[stop][0] == '_')
        stop += 1
      end
      word = chars[at...stop].join(&.[0])
      if stop < chars.size && chars[stop][1]
        return "A value cannot stand where a type stands. Write the type, and put the value in its brackets, as h2[{title}]."
      end
      type = word.downcase
      unless TYPES.includes?(type)
        shown = word.empty? ? chars[at][0].to_s : word
        return "#{shown} is no type of thing in a note; a query takes #{TYPES.join(", ")}."
      end
      return {Part.new(type, nil, direct), stop} unless chars[stop]? == {'[', false}
      close = closing(chars, stop) || return "Close the [ after #{word} with a ]."
      {Part.new(type, pattern(chars[(stop + 1)...close]), direct), close + 1}
    end

    # The bracket that closes the one at `open`, brackets typed inside it
    # nesting: `h2[What a run records [ruled]]`.
    private def self.closing(chars : Array({Char, Bool}), open : Int32) : Int32?
      depth = 0
      (open...chars.size).each do |k|
        c, value = chars[k]
        next if value
        depth += 1 if c == '['
        depth -= 1 if c == ']'
        return k if depth.zero?
      end
      nil
    end

    # The characters back as pieces, typed and filled apart.
    private def self.pattern(chars : Array({Char, Bool})) : Filled
      Filled.new(chars.chunk_while { |a, b| a[1] == b[1] }.map { |run| {run.join(&.[0]), run[0][1]} }.to_a)
    end
  end
end
